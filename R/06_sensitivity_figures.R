# =============================================================================
# 06_sensitivity_figures.R
#
# Figures from the sensitivity analysis (R/05_sensitivity.R):
#   figures/sensitivity.png        average estimate across gamma, by mechanism and rate
#   figures/sensitivity_real.png   real comment skipping, 2002-2008
#
# Run from the repository root:
#   Rscript R/06_sensitivity_figures.R
# =============================================================================

suppressPackageStartupMessages({ library(dplyr); library(ggplot2) })

g <- read.csv("results/sensitivity_full_by_gamma.csv")
real <- read.csv("results/sensitivity_real_2002_2008.csv")

ESTIMANDS <- c(mean_tone = "Mean comment tone", pct_workload = "Share mentioning workload (%)")
MECHS <- c(MCAR = "At random",
           MAR_rating = "Satisfied students\nskip (rating)",
           MNAR_tone = "Positive comments\ngo unwritten (tone)",
           MNAR_workload = "Workload complaints\nget written (content)")
INK <- "#191919"; INK_2 <- "#666666"; GRID <- "#e6e6e6"; ZERO <- "#3d3d3d"
# Grayscale: missing rates differ by shade, marker, and line type
RATE_COLS <- c("30% missing" = "#a6a6a6", "50% missing" = "#5c5c5c", "80% missing" = "#000000")
RATE_SHAPES <- c("30% missing" = 1, "50% missing" = 17, "80% missing" = 15)
RATE_LTYS <- c("30% missing" = "dotted", "50% missing" = "dashed", "80% missing" = "solid")

theme_study <- theme_minimal(base_size = 11) +
  theme(text = element_text(colour = INK), axis.text = element_text(colour = INK_2),
        panel.grid.minor = element_blank(), panel.grid.major = element_line(colour = GRID, linewidth = 0.3),
        strip.text = element_text(face = "bold", colour = INK, size = 9.5),
        plot.title = element_text(face = "bold", size = 13), plot.subtitle = element_text(colour = INK_2),
        legend.position = "top", legend.title = element_blank(), plot.background = element_rect(fill = "white", colour = NA))

pct <- function(estimand, x) ifelse(estimand == "pct_workload", 100 * x, x)

# ---- Simulation ----------------------------------------------------------------
sim <- g %>% filter(estimand %in% names(ESTIMANDS)) %>%
  mutate(mean_estimate = pct(estimand, mean_estimate), truth = pct(estimand, truth),
         estimand = factor(ESTIMANDS[estimand], levels = ESTIMANDS),
         mechanism = factor(MECHS[mechanism], levels = MECHS),
         rate = factor(paste0(100 * rate, "% missing"), levels = names(RATE_COLS)))
truth_lines <- sim %>% distinct(estimand, truth)
# The strength that generated the missing comments (on the analyst's scale)
generating <- expand.grid(mechanism = names(MECHS), estimand = names(ESTIMANDS), stringsAsFactors = FALSE) %>%
  mutate(gamma = case_when(mechanism == "MNAR_tone" & estimand == "mean_tone" ~ 1,
                           mechanism == "MNAR_workload" & estimand == "pct_workload" ~ -1,
                           TRUE ~ 0),
         estimand = factor(ESTIMANDS[estimand], levels = ESTIMANDS),
         mechanism = factor(MECHS[mechanism], levels = MECHS)) %>%
  left_join(truth_lines, by = "estimand")

p_sim <- ggplot(sim, aes(gamma, mean_estimate, colour = rate, shape = rate, linetype = rate)) +
  geom_vline(xintercept = 0, colour = "#d0d0d0", linewidth = 0.5) +
  geom_hline(data = truth_lines, aes(yintercept = truth), linetype = "dashed", colour = ZERO, linewidth = 0.4) +
  geom_line(linewidth = 0.8) + geom_point(size = 2.4, stroke = 1) +
  geom_point(data = generating, aes(gamma, truth), inherit.aes = FALSE,
             shape = 21, size = 6, stroke = 1, colour = INK, fill = NA) +
  facet_grid(estimand ~ mechanism, scales = "free_y") +
  scale_colour_manual(values = RATE_COLS) + scale_shape_manual(values = RATE_SHAPES) +
  scale_linetype_manual(values = RATE_LTYS) +
  scale_x_continuous(breaks = seq(-1.5, 1.5, 0.5)) +
  labs(title = "The corrected estimate depends on what is assumed about why comments go missing",
       subtitle = paste0("Average weighting estimate when the analyst assumes skipping rises by γ log-odds per SD of the comment's tone ",
                         "(top) or workload\nmention (bottom), among students with the same ratings. γ = 0 is missing at random. ",
                         "Dashed line: population value.\nBlack ring: the strength that generated the missing comments. ",
                         "500 replications per condition."),
       x = "Assumed γ (log-odds of skipping per SD of the comment's content)", y = "Average estimate") +
  theme_study
ggsave("figures/sensitivity.png", p_sim, width = 11, height = 6.4, dpi = 200)

# ---- Real skipping, 2002-2008 --------------------------------------------------
cc <- real %>% filter(method == "commenters_only") %>%
  mutate(estimate = pct(estimand, estimate), estimand = factor(ESTIMANDS[estimand], levels = ESTIMANDS))
tw <- real %>% filter(method == "tilted_weighting", estimand %in% names(ESTIMANDS)) %>%
  mutate(across(c(estimate, lower, upper), ~ pct(estimand, .x)),
         estimand = factor(ESTIMANDS[estimand], levels = ESTIMANDS))

p_real <- ggplot(tw, aes(gamma, estimate)) +
  geom_vline(xintercept = 0, colour = "#d0d0d0", linewidth = 0.5) +
  geom_ribbon(aes(ymin = lower, ymax = upper), fill = "#000000", alpha = 0.12) +
  geom_line(colour = "#000000", linewidth = 0.8) + geom_point(colour = "#000000", size = 1.8) +
  geom_hline(data = cc, aes(yintercept = estimate), linetype = "dashed", colour = "#6e6e6e", linewidth = 0.5) +
  facet_wrap(~ estimand, scales = "free_y") +
  labs(title = "Real comment skipping (2002-2008): how much could the unwritten comments change the summaries?",
       subtitle = paste0("Weighting estimate with 95% cluster-bootstrap interval across the assumed γ; dashed grey line: ",
                         "written comments only."),
       x = "Assumed γ (log-odds of skipping per SD of the comment's content)", y = "Estimate") +
  theme_study
ggsave("figures/sensitivity_real.png", p_real, width = 10, height = 4.4, dpi = 200)
cat("Wrote figures/sensitivity.png and figures/sensitivity_real.png\n")
