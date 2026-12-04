# =============================================================================
# 05_sensitivity.R
#
# Sensitivity analysis for comments that go missing because of what they would
# have said (missing not at random).
#
# The corrections in 03_simulation.R assume that, among students who gave the
# same ratings, written and unwritten comments are alike. This script replaces
# that assumption with a selection model whose strength the analyst sets
# (exponential tilting; Rotnitzky, Robins, & Scharfstein, 1998):
#
#   logit P(comment missing | ratings, y) = h(ratings) + gamma * y / sd(y)
#
# gamma is the extra log-odds of skipping for a comment 1 SD higher on y (tone,
# or mentioning workload) than a comment from a student with the same ratings;
# sd(y) is the SD among written comments. gamma = 0 is missing at random. For
# each gamma, h() is linear in the ratings and year and is estimated by
# calibration: the weights 1 + exp(h + gamma * y / sd(y)) on written comments
# reproduce the rating totals of the posts whose comment is missing. Intervals
# come from a cluster bootstrap that resamples professors and re-solves the
# calibration in each resample.
#
#   Part 1 (simulation): the sampling design and missingness mechanisms of
#     03_simulation.R. Estimates across gamma, and how often the range of
#     intervals over a plausible range of gamma contains the population value.
#   Part 2 (real skipping): posts from 2002-2008, when comments were optional.
#
# Run from the repository root (after python/01_build_features.py):
#   Rscript R/05_sensitivity.R pilot
#   Rscript R/05_sensitivity.R full
# =============================================================================

suppressPackageStartupMessages({ library(dplyr); library(purrr); library(future); library(furrr) })

args <- commandArgs(trailingOnly = TRUE)
MODE <- if (length(args) > 0) args[1] else "pilot"
SETTINGS <- list(
  pilot = list(reps = 20,  rates = c(0.5, 0.8),      boot = 200),
  full  = list(reps = 500, rates = c(0.3, 0.5, 0.8), boot = 200)
)[[MODE]]
stopifnot(!is.null(SETTINGS))

SEED        <- 2026
N_PROF      <- 150
BETA        <- 1
SIGMA_PROF  <- 0.5
MECHANISMS  <- c("MCAR", "MAR_rating", "MNAR_tone", "MNAR_workload")
GAMMAS      <- seq(-1.5, 1.5, by = 0.5)       # simulation grid
RANGES      <- list("0.5" = 0.5, "1" = 1)     # plausible ranges: |gamma| <= 0.5 or 1
REAL_GAMMAS <- seq(-2, 2, by = 0.25)          # real-data grid
REAL_BOOT   <- 1000

all_posts <- read.csv("data/processed/rmp_features.csv")
posts <- all_posts[all_posts$commented == 1, ]
truth <- c(mean_tone             = mean(posts$tone),
           pct_workload          = mean(posts$workload),
           slope_tone_difficulty = unname(coef(lm(tone ~ difficulty, data = posts))[2]))
prof_ids <- unique(posts$cluster)

# ---- Missingness (as in 03_simulation.R) --------------------------------------
z <- function(x) (x - mean(x)) / sd(x)
make_missing <- function(d, mechanism, rate) {
  u <- rnorm(length(unique(d$cluster)), 0, SIGMA_PROF)[match(d$cluster, unique(d$cluster))]
  score <- switch(mechanism, MCAR = 0, MAR_rating = z(d$star),
                  MNAR_tone = z(d$tone), MNAR_workload = -z(d$workload))
  lp <- function(a) a + BETA * score + u
  a <- uniroot(function(a) mean(plogis(lp(a))) - rate, c(-20, 20))$root
  d$R <- as.integer(runif(nrow(d)) >= plogis(lp(a)))
  d$tone[d$R == 0] <- NA
  d$workload[d$R == 0] <- NA
  d
}

# ---- Tilted weighting estimator ----------------------------------------------
# Covariates of h(): intercept, quality, difficulty, year (scaled for stability;
# the fitted weights do not depend on the scaling)
design <- function(d) {
  X <- cbind(1, scale(d$star), scale(d$difficulty), scale(d$year))
  X[, colSums(!is.finite(X)) == 0, drop = FALSE]
}

# Solve sum_{written} exp(X theta + off) X = sum_{missing} X by Newton's method
# on the convex objective sum(exp(X theta + off)) - theta' T0
calibrate <- function(X1, off, T0, theta) {
  theta[1] <- theta[1] + log(T0[1] / sum(exp(drop(X1 %*% theta) + off)))
  tol <- 1e-9 * sum(abs(T0))
  for (it in 1:100) {
    e <- exp(drop(X1 %*% theta) + off)
    g <- drop(crossprod(X1, e)) - T0
    if (max(abs(g)) < tol) return(theta)
    step <- tryCatch(solve(crossprod(X1, e * X1), g), error = function(err) NULL)
    if (is.null(step)) return(NULL)
    obj <- sum(e) - sum(theta * T0); t <- 1
    repeat {
      cand <- theta - t * step
      obj_new <- sum(exp(drop(X1 %*% cand) + off)) - sum(cand * T0)
      if (is.finite(obj_new) && obj_new <= obj + 1e-12 * abs(obj)) break
      t <- t / 2
      if (t < 1e-10) return(if (max(abs(g)) < 1e3 * tol) theta else NULL)
    }
    theta <- cand
  }
  NULL
}

# Estimates for every gamma. scales: SDs of tone and workload among written
# comments in the analysed data set (held fixed across bootstrap resamples).
tilted <- function(X, R, tone, workload, difficulty, gammas, scales) {
  obs <- R == 1
  X1 <- X[obs, , drop = FALSE]; T0 <- colSums(X[!obs, , drop = FALSE])
  y_t <- tone[obs]; y_w <- workload[obs]; x_d <- difficulty[obs]
  start <- c(log(sum(!obs) / sum(obs)), rep(0, ncol(X) - 1))
  th_t <- th_w <- start
  out <- matrix(NA_real_, length(gammas), 3,
                dimnames = list(NULL, c("mean_tone", "slope_tone_difficulty", "pct_workload")))
  for (k in seq_along(gammas)) {
    off_t <- gammas[k] * y_t / scales[["tone"]]
    th <- calibrate(X1, off_t, T0, th_t)
    if (!is.null(th)) {
      th_t <- th
      w <- 1 + exp(drop(X1 %*% th) + off_t)
      mt <- sum(w * y_t) / sum(w); md <- sum(w * x_d) / sum(w)
      out[k, "mean_tone"] <- mt
      out[k, "slope_tone_difficulty"] <- sum(w * (x_d - md) * (y_t - mt)) / sum(w * (x_d - md)^2)
    }
    off_w <- gammas[k] * y_w / scales[["workload"]]
    th <- calibrate(X1, off_w, T0, th_w)
    if (!is.null(th)) {
      th_w <- th
      w <- 1 + exp(drop(X1 %*% th) + off_w)
      out[k, "pct_workload"] <- sum(w * y_w) / sum(w)
    }
  }
  out
}

# Point estimates and cluster-bootstrap intervals for one data set
sensitivity <- function(d, gammas, B) {
  X <- design(d)
  obs <- d$R == 1
  scales <- c(tone = sd(d$tone[obs]), workload = sd(d$workload[obs]))
  run <- function(idx) tilted(X[idx, , drop = FALSE], d$R[idx], d$tone[idx], d$workload[idx],
                              d$difficulty[idx], gammas, scales)
  est_m <- run(seq_len(nrow(d)))
  rows <- split(seq_len(nrow(d)), d$cluster); profs <- names(rows)
  boots <- replicate(B, run(unlist(rows[sample(profs, length(profs), replace = TRUE)], use.names = FALSE)),
                     simplify = "array")
  se_m <- apply(boots, c(1, 2), sd, na.rm = TRUE)
  ok_m <- apply(boots, c(1, 2), function(v) mean(is.finite(v)))
  bind_rows(lapply(colnames(est_m), function(nm) {
    est <- est_m[, nm]; se <- se_m[, nm]
    tibble(estimand = nm, gamma = gammas, estimate = est, se = se,
           lower = est - qnorm(0.975) * se, upper = est + qnorm(0.975) * se, boot_ok = ok_m[, nm])
  }))
}

# ---- Part 1: simulation ------------------------------------------------------
run_one <- function(rep_id, mechanism, rate) {
  d <- posts[posts$cluster %in% sample(prof_ids, N_PROF), ]
  d <- make_missing(d, mechanism, rate)
  sensitivity(d, GAMMAS, SETTINGS$boot) %>%
    mutate(rep = rep_id, mechanism = mechanism, rate = rate)
}

conditions <- expand.grid(rep = seq_len(SETTINGS$reps), mechanism = MECHANISMS,
                          rate = SETTINGS$rates, stringsAsFactors = FALSE)
plan(multisession, workers = max(1, parallel::detectCores() - 1))
start <- Sys.time()
reps <- future_pmap_dfr(conditions, function(rep, mechanism, rate) run_one(rep, mechanism, rate),
                        .options = furrr_options(seed = SEED))
plan(sequential)
elapsed <- round(as.numeric(difftime(Sys.time(), start, units = "mins")), 1)
reps <- reps %>% mutate(truth = truth[estimand])

dir.create("results", showWarnings = FALSE)
write.csv(reps, sprintf("results/sensitivity_%s_replications.csv", MODE), row.names = FALSE)

by_gamma <- reps %>%
  group_by(mechanism, rate, estimand, gamma) %>%
  summarise(truth = first(truth), mean_estimate = mean(estimate, na.rm = TRUE),
            bias = mean(estimate - truth, na.rm = TRUE),
            coverage = mean(lower <= truth & truth <= upper, na.rm = TRUE),
            width = mean(upper - lower, na.rm = TRUE),
            failed = mean(!is.finite(estimate)), .groups = "drop")
write.csv(by_gamma, sprintf("results/sensitivity_%s_by_gamma.csv", MODE), row.names = FALSE)

# Reporting the range of intervals over |gamma| <= g
by_range <- bind_rows(lapply(names(RANGES), function(g) {
  reps %>% filter(abs(gamma) <= RANGES[[g]] + 1e-9) %>%
    group_by(mechanism, rate, estimand, rep) %>%
    summarise(truth = first(truth), lower = min(lower), upper = max(upper),
              est_low = min(estimate), est_high = max(estimate), .groups = "drop") %>%
    group_by(mechanism, rate, estimand) %>%
    summarise(range = paste0("|gamma| <= ", g), coverage = mean(lower <= truth & truth <= upper, na.rm = TRUE),
              width = mean(upper - lower, na.rm = TRUE),
              estimate_spread = mean(est_high - est_low, na.rm = TRUE), .groups = "drop")
}))
write.csv(by_range, sprintf("results/sensitivity_%s_by_range.csv", MODE), row.names = FALSE)

# ---- Part 2: real skipping, 2002-2008 ----------------------------------------
set.seed(SEED)
real <- all_posts %>% filter(year <= 2008) %>% mutate(R = commented)
real_res <- sensitivity(real, REAL_GAMMAS, REAL_BOOT)
cc <- real[real$R == 1, ]
cc_se <- function(y) sqrt(sum(tapply(y - mean(y), cc$cluster, sum)^2)) / length(y)
real_res <- bind_rows(
  tibble(estimand = c("mean_tone", "pct_workload"), gamma = NA_real_,
         estimate = c(mean(cc$tone), mean(cc$workload)), se = c(cc_se(cc$tone), cc_se(cc$workload))) %>%
    mutate(lower = estimate - qnorm(0.975) * se, upper = estimate + qnorm(0.975) * se,
           method = "commenters_only"),
  real_res %>% mutate(method = "tilted_weighting"))
write.csv(real_res, "results/sensitivity_real_2002_2008.csv", row.names = FALSE)

cat(sprintf("Mode: %s | %d reps per condition | B = %d | %.1f minutes\n",
            MODE, SETTINGS$reps, SETTINGS$boot, elapsed))
cat(sprintf("Real data: %d posts from %d professors, %.1f%% without a comment\n",
            nrow(real), length(unique(real$cluster)), 100 * mean(real$R == 0)))
