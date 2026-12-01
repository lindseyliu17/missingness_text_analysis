# =============================================================================
# 03_simulation.R
#
# When students skip the comment box, are summaries of the comments that were
# written biased, and can the ratings everyone gave correct them?
#
# Population: RateMyProfessor posts with a comment (He, 2020), clustered within
# professors. Each replication samples professors (all of their posts), deletes
# comments under one of four mechanisms, and estimates three text-derived
# quantities with:
#   commenters_only   comments that were written (cluster-robust intervals)
#   ipw / aipw        inverse probability weighting and augmented IPW (doubly
#                     robust), with naive intervals and cluster-bootstrap
#                     intervals that refit every model in each resample
#   mi                multiple imputation, single-level (naive) or with
#                     professor-level means and cluster-robust pooled variances
#
# Run from the repository root (after python/01_build_features.py):
#   Rscript R/03_simulation.R pilot
#   Rscript R/03_simulation.R full
# =============================================================================

suppressPackageStartupMessages({
  library(mice); library(dplyr); library(purrr); library(future); library(furrr)
})

args <- commandArgs(trailingOnly = TRUE)
MODE <- if (length(args) > 0) args[1] else "pilot"
SETTINGS <- list(
  pilot = list(reps = 30,  rates = c(0.5, 0.8),      boot = 200, m = 20),
  full  = list(reps = 500, rates = c(0.3, 0.5, 0.8), boot = 200, m = 20)
)[[MODE]]
stopifnot(!is.null(SETTINGS))

SEED       <- 2026
N_PROF     <- 150    # professors per sample (about 2,000 posts)
BETA       <- 1      # log-odds of a missing comment per SD of the driving variable
SIGMA_PROF <- 0.5    # SD of the professor-level effect on skipping the comment
MECHANISMS <- c("MCAR", "MAR_rating", "MNAR_tone", "MNAR_workload")
X_FORMULA  <- "star + difficulty + year"   # online courses (2% of posts) are too rare to model

posts <- read.csv("data/processed/rmp_features.csv")
posts <- posts[posts$commented == 1, ]
truth <- c(
  mean_tone             = mean(posts$tone),
  pct_workload          = mean(posts$workload),
  slope_tone_difficulty = unname(coef(lm(tone ~ difficulty, data = posts))[2])
)
prof_ids <- unique(posts$cluster)

# ---- Missingness ------------------------------------------------------------
z <- function(x) (x - mean(x)) / sd(x)

make_missing <- function(d, mechanism, rate) {
  u <- rnorm(length(unique(d$cluster)), 0, SIGMA_PROF)[match(d$cluster, unique(d$cluster))]
  score <- switch(mechanism,
    MCAR          = 0,
    MAR_rating    = z(d$star),        # satisfied students skip the comment more often
    MNAR_tone     = z(d$tone),        # positive comments go unwritten more often
    MNAR_workload = -z(d$workload))   # workload complaints are written more often
  lp <- function(a) a + BETA * score + u
  a <- uniroot(function(a) mean(plogis(lp(a))) - rate, c(-20, 20))$root
  d$R <- as.integer(runif(nrow(d)) >= plogis(lp(a)))
  d$tone[d$R == 0] <- NA
  d$workload[d$R == 0] <- NA
  d
}

# ---- Helpers ----------------------------------------------------------------
ci <- function(name, method, est, se, df = Inf) {
  q <- if (is.finite(df)) qt(0.975, df) else qnorm(0.975)
  tibble(estimand = name, method = method, estimate = est, lower = est - q * se, upper = est + q * se)
}

# Cluster-robust SE of a mean or weighted mean from per-observation influence values
cluster_se <- function(inf, cluster, n) sqrt(sum(tapply(inf, cluster, sum)^2)) / n

# Weighted least squares slope with a sandwich variance (cluster-robust if cluster is given)
wls_slope <- function(y, x, w = rep(1, length(y)), cluster = NULL) {
  X <- cbind(1, x); bread <- solve(crossprod(X, w * X))
  b <- bread %*% crossprod(X, w * y); e <- as.vector(y - X %*% b)
  s <- w * e * X
  meat <- if (is.null(cluster)) crossprod(s) else crossprod(rowsum(s, cluster))
  c(est = b[2], se = sqrt((bread %*% meat %*% bread)[2, 2]))
}

# ---- Estimators -------------------------------------------------------------
estimate_cc <- function(d) {
  cc <- d[d$R == 1, ]; n <- nrow(cc)
  s <- wls_slope(cc$tone, cc$difficulty, cluster = cc$cluster)
  bind_rows(
    ci("mean_tone", "commenters_only", mean(cc$tone), cluster_se(cc$tone - mean(cc$tone), cc$cluster, n)),
    ci("pct_workload", "commenters_only", mean(cc$workload), cluster_se(cc$workload - mean(cc$workload), cc$cluster, n)),
    ci("slope_tone_difficulty", "commenters_only", s[["est"]], s[["se"]]))
}

# Point estimates and naive SEs for IPW and AIPW (naive: ignore clustering and
# treat the estimated probabilities of commenting as known)
weighting_estimates <- function(d) {
  n <- nrow(d)
  p <- pmax(fitted(glm(as.formula(paste("R ~", X_FORMULA)), family = binomial, data = d)), 0.01)
  w <- d$R / p
  y_tone <- ifelse(d$R == 1, d$tone, 0); y_work <- ifelse(d$R == 1, d$workload, 0)
  hajek <- function(y) {
    est <- sum(w * y) / sum(w); inf <- w * (y - est) / mean(w)
    c(est = est, se = sqrt(sum(inf^2)) / n)
  }
  obs <- d$R == 1
  ipw_slope <- wls_slope(d$tone[obs], d$difficulty[obs], w = 1 / p[obs])
  cc <- d[obs, ]
  m_tone <- predict(lm(as.formula(paste("tone ~", X_FORMULA)), data = cc), newdata = d)
  m_work <- predict(glm(as.formula(paste("workload ~", X_FORMULA)), family = binomial, data = cc),
                    newdata = d, type = "response")
  psi_tone <- m_tone + w * (y_tone - m_tone)
  psi_work <- m_work + w * (y_work - m_work)
  aipw_slope <- wls_slope(psi_tone, d$difficulty)
  list(
    ipw  = rbind(mean_tone = hajek(y_tone), pct_workload = hajek(y_work), slope_tone_difficulty = ipw_slope),
    aipw = rbind(mean_tone = c(mean(psi_tone), sd(psi_tone) / sqrt(n)),
                 pct_workload = c(mean(psi_work), sd(psi_work) / sqrt(n)),
                 slope_tone_difficulty = aipw_slope))
}

estimate_weighting <- function(d, B) {
  full <- weighting_estimates(d)
  # Cluster bootstrap: resample professors, refit the propensity and outcome models
  profs <- unique(d$cluster); rows <- split(seq_len(nrow(d)), d$cluster)
  boots <- replicate(B, {
    pick <- sample(profs, length(profs), replace = TRUE)
    idx <- unlist(rows[as.character(pick)], use.names = FALSE)
    db <- d[idx, ]; db$cluster <- rep(seq_along(pick), lengths(rows[as.character(pick)]))
    e <- weighting_estimates(db)
    c(e$ipw[, 1], e$aipw[, 1])
  })
  k <- nrow(full$ipw); se_boot <- apply(boots, 1, sd)
  out <- list()
  for (j in seq_len(k)) {
    nm <- rownames(full$ipw)[j]
    out[[length(out) + 1]] <- ci(nm, "ipw_naive", full$ipw[j, 1], full$ipw[j, 2])
    out[[length(out) + 1]] <- ci(nm, "ipw_bootstrap", full$ipw[j, 1], se_boot[j])
    out[[length(out) + 1]] <- ci(nm, "aipw_naive", full$aipw[j, 1], full$aipw[j, 2])
    out[[length(out) + 1]] <- ci(nm, "aipw_bootstrap", full$aipw[j, 1], se_boot[k + j])
  }
  bind_rows(out)
}

estimate_mi <- function(d, m, cluster_aware) {
  dd <- d[, c("tone", "workload", "star", "difficulty", "year")]
  if (cluster_aware) {
    dd$prof_star <- ave(d$star, d$cluster)
    dd$prof_difficulty <- ave(d$difficulty, d$cluster)
  }
  dd$workload <- factor(dd$workload, levels = c(0, 1))
  meth <- make.method(dd); meth["tone"] <- "pmm"; meth["workload"] <- "logreg"
  imp <- mice(dd, m = m, method = meth, maxit = 5, printFlag = FALSE)
  label <- if (cluster_aware) "mi_cluster" else "mi_naive"
  if (!cluster_aware) {
    pool_one <- function(f, row, name) {
      s <- summary(pool(with(imp, lm(as.formula(f)))), conf.int = TRUE)[row, ]
      tibble(estimand = name, method = label, estimate = s$estimate, lower = s$`2.5 %`, upper = s$`97.5 %`)
    }
    return(bind_rows(pool_one("tone ~ 1", 1, "mean_tone"),
                     pool_one("I(as.numeric(as.character(workload))) ~ 1", 1, "pct_workload"),
                     pool_one("tone ~ difficulty", 2, "slope_tone_difficulty")))
  }
  # Rubin's rules with cluster-robust within-imputation variances
  n <- nrow(d)
  per_imp <- map(seq_len(m), function(i) {
    cd <- complete(imp, i); wl <- as.numeric(as.character(cd$workload))
    s <- wls_slope(cd$tone, cd$difficulty, cluster = d$cluster)
    rbind(mean_tone = c(mean(cd$tone), cluster_se(cd$tone - mean(cd$tone), d$cluster, n)),
          pct_workload = c(mean(wl), cluster_se(wl - mean(wl), d$cluster, n)),
          slope_tone_difficulty = s)
  })
  ests <- sapply(per_imp, function(x) x[, 1]); vars <- sapply(per_imp, function(x) x[, 2]^2)
  bind_rows(map(rownames(per_imp[[1]]), function(nm) {
    q <- ests[nm, ]; W <- mean(vars[nm, ]); Bv <- var(q); Tv <- W + (1 + 1 / m) * Bv
    df <- (m - 1) * (1 + W / ((1 + 1 / m) * Bv))^2
    ci(nm, label, mean(q), sqrt(Tv), df)
  }))
}

# ---- One replication --------------------------------------------------------
run_one <- function(rep_id, mechanism, rate) {
  d <- posts[posts$cluster %in% sample(prof_ids, N_PROF), ]
  d <- make_missing(d, mechanism, rate)
  bind_rows(estimate_cc(d),
            estimate_weighting(d, SETTINGS$boot),
            estimate_mi(d, SETTINGS$m, cluster_aware = FALSE),
            estimate_mi(d, SETTINGS$m, cluster_aware = TRUE)) %>%
    mutate(rep = rep_id, mechanism = mechanism, rate = rate,
           n_posts = nrow(d), prop_missing = 1 - mean(d$R))
}

# ---- Run --------------------------------------------------------------------
conditions <- expand.grid(rep = seq_len(SETTINGS$reps), mechanism = MECHANISMS,
                          rate = SETTINGS$rates, stringsAsFactors = FALSE)
plan(multisession, workers = max(1, parallel::detectCores() - 1))
start <- Sys.time()
results <- future_pmap_dfr(conditions, function(rep, mechanism, rate) run_one(rep, mechanism, rate),
                           .options = furrr_options(seed = SEED))
plan(sequential)
elapsed <- round(as.numeric(difftime(Sys.time(), start, units = "mins")), 1)

results <- results %>% mutate(truth = truth[estimand])
dir.create("results", showWarnings = FALSE)
write.csv(results, sprintf("results/%s_replications.csv", MODE), row.names = FALSE)
summary_tbl <- results %>%
  group_by(mechanism, rate, estimand, method) %>%
  summarise(bias = mean(estimate - truth), rmse = sqrt(mean((estimate - truth)^2)),
            coverage = mean(lower <= truth & truth <= upper), width = mean(upper - lower),
            .groups = "drop")
write.csv(summary_tbl, sprintf("results/%s_summary.csv", MODE), row.names = FALSE)
cat(sprintf("Mode: %s | %d reps per condition | %d professors per sample | B = %d | m = %d | %.1f minutes\n",
            MODE, SETTINGS$reps, N_PROF, SETTINGS$boot, SETTINGS$m, elapsed))
cat("Population values:", paste(names(truth), round(truth, 3), collapse = "; "), "\n")
