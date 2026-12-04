# =============================================================================
# 07_quality_check.R
#
# How much of the recovery comes from the quality rating?
#
# In the scenario where positive comments go unwritten (50% missing), the
# corrections in 03_simulation.R recover about two thirds of the bias. They use
# quality, difficulty, and year together. Comparing scenarios cannot isolate
# the quality rating, because each scenario changes both the outcome and how
# comments are selected. This check holds both fixed: it regenerates the exact
# samples and deletion masks of the main simulation (same seed, same order of
# conditions, same random draws) and fits one estimator, inverse probability
# weighting, with three sets of predictors on each sample:
#
#   difficulty + year            without the quality rating
#   quality                      the quality rating alone
#   quality + difficulty + year  as in the main simulation
#
# The last set reproduces the main simulation's weighting estimates exactly,
# which confirms that the samples and masks are the same. Intervals use the
# cluster bootstrap of the main simulation (200 resamples of professors,
# refitting the model in each).
#
# Run from the repository root (after R/03_simulation.R full):
#   Rscript R/07_quality_check.R
# =============================================================================

suppressPackageStartupMessages({ library(dplyr); library(purrr); library(future); library(furrr) })

# Settings of the main simulation (must match R/03_simulation.R, mode "full")
SEED <- 2026; REPS <- 500; RATES <- c(0.3, 0.5, 0.8); B <- 200
N_PROF <- 150; BETA <- 1; SIGMA_PROF <- 0.5
MECHANISMS <- c("MCAR", "MAR_rating", "MNAR_tone", "MNAR_workload")
CHECK <- list(mechanism = "MNAR_tone", rate = 0.5)
PREDICTORS <- c(without_quality = "difficulty + year",
                quality_only    = "star",
                all_three       = "star + difficulty + year")

posts <- read.csv("data/processed/rmp_features.csv")
posts <- posts[posts$commented == 1, ]
truth <- c(mean_tone             = mean(posts$tone),
           pct_workload          = mean(posts$workload),
           slope_tone_difficulty = unname(coef(lm(tone ~ difficulty, data = posts))[2]))
prof_ids <- unique(posts$cluster)

z <- function(x) (x - mean(x)) / sd(x)
make_missing <- function(d, mechanism, rate) {   # as in 03_simulation.R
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

# Hajek IPW estimates, as in weighting_estimates() of 03_simulation.R
ipw <- function(d, predictors) {
  p <- pmax(fitted(glm(as.formula(paste("R ~", predictors)), family = binomial, data = d)), 0.01)
  obs <- d$R == 1; w <- 1 / p[obs]
  y <- d$tone[obs]; x <- d$difficulty[obs]
  mt <- sum(w * y) / sum(w); mx <- sum(w * x) / sum(w)
  c(mean_tone = mt, pct_workload = sum(w * d$workload[obs]) / sum(w),
    slope_tone_difficulty = sum(w * (x - mx) * (y - mt)) / sum(w * (x - mx)^2))
}

check_one <- function(rep_id, mechanism, rate) {
  if (mechanism != CHECK$mechanism || rate != CHECK$rate) return(NULL)
  # Same first draws as run_one() in 03_simulation.R: the sample, then the mask
  d <- posts[posts$cluster %in% sample(prof_ids, N_PROF), ]
  d <- make_missing(d, mechanism, rate)
  # Same professor resamples as estimate_weighting() in 03_simulation.R
  profs <- unique(d$cluster); rows <- split(seq_len(nrow(d)), d$cluster)
  boot_idx <- replicate(B, unlist(rows[as.character(sample(profs, length(profs), replace = TRUE))],
                                  use.names = FALSE), simplify = FALSE)
  obs <- d$R == 1
  cc <- c(mean_tone = mean(d$tone[obs]), pct_workload = mean(d$workload[obs]),
          slope_tone_difficulty = unname(coef(lm(tone ~ difficulty, data = d[obs, ]))[2]))
  bind_rows(
    tibble(rep = rep_id, predictors = "commenters_only", estimand = names(cc), estimate = cc, se = NA_real_),
    imap_dfr(PREDICTORS, function(f, label) {
      est <- ipw(d, f)
      boots <- sapply(boot_idx, function(idx) ipw(d[idx, ], f))  # same resamples for every set
      tibble(rep = rep_id, predictors = label, estimand = names(est), estimate = est,
             se = apply(boots, 1, sd))
    }))
}

conditions <- expand.grid(rep = seq_len(REPS), mechanism = MECHANISMS, rate = RATES, stringsAsFactors = FALSE)
plan(multisession, workers = max(1, parallel::detectCores() - 1))
start <- Sys.time()
res <- future_pmap_dfr(conditions, check_one, .options = furrr_options(seed = SEED))
plan(sequential)
elapsed <- round(as.numeric(difftime(Sys.time(), start, units = "mins")), 1)

res <- res %>% mutate(truth = truth[estimand], lower = estimate - qnorm(0.975) * se,
                      upper = estimate + qnorm(0.975) * se)

# Confirm that the samples and masks match the main simulation
main <- read.csv(gzfile("results/full_replications.csv.gz")) %>%
  filter(mechanism == CHECK$mechanism, rate == CHECK$rate, method %in% c("ipw_bootstrap", "commenters_only")) %>%
  mutate(predictors = ifelse(method == "ipw_bootstrap", "all_three", "commenters_only")) %>%
  select(rep, predictors, estimand, main_estimate = estimate, main_upper = upper)
match_check <- inner_join(res, main, by = c("rep", "predictors", "estimand"))
max_diff <- max(abs(match_check$estimate - match_check$main_estimate))
ipw_rows <- match_check$predictors == "all_three"
max_diff_upper <- max(abs(match_check$upper[ipw_rows] - match_check$main_upper[ipw_rows]))
stopifnot(nrow(match_check) == 2 * 3 * REPS, max_diff < 1e-8)

summary_tbl <- res %>%
  group_by(predictors, estimand) %>%
  summarise(truth = first(truth), mean_estimate = mean(estimate), bias = mean(estimate - truth),
            rmse = sqrt(mean((estimate - truth)^2)),
            coverage = if (all(is.na(se))) NA_real_ else mean(lower <= truth & truth <= upper),
            width = mean(upper - lower), .groups = "drop") %>%
  group_by(estimand) %>%
  mutate(share_of_bias_removed = 1 - bias / bias[predictors == "commenters_only"]) %>%
  ungroup() %>%
  arrange(estimand, match(predictors, c("commenters_only", names(PREDICTORS))))

write.csv(res, "results/quality_check_replications.csv", row.names = FALSE)
write.csv(summary_tbl, "results/quality_check_summary.csv", row.names = FALSE)
cat(sprintf("Quality check: %s, %.0f%% missing | %d reps | B = %d | %.1f minutes\n",
            CHECK$mechanism, 100 * CHECK$rate, REPS, B, elapsed))
cat(sprintf("Matches the main simulation: largest difference %.1e in estimates, %.1e in interval limits\n",
            max_diff, max_diff_upper))
print(as.data.frame(summary_tbl %>% mutate(across(where(is.numeric), ~ round(.x, 3)))))
