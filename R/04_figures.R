# =============================================================================
# 04_figures.R
#
# Figures from the full simulation (results/full_summary.csv):
#   figures/bias.png       bias of each point estimator by mechanism and rate
#   figures/coverage.png   coverage of naive vs cluster-aware 95% intervals
#
# Run from the repository root:
#   Rscript R/04_figures.R
# =============================================================================

suppressPackageStartupMessages({ library(dplyr); library(ggplot2) })

s <- read.csv("results/full_summary.csv")

ESTIMANDS <- c(mean_tone = "Mean comment tone",
               pct_workload = "Share mentioning workload",
               slope_tone_difficulty = "Slope of tone on difficulty")
MECHS <- c(MCAR = "At random",
           MAR_rating = "Satisfied students\nskip (rating)",
           MNAR_tone = "Positive comments\ngo unwritten (tone)",
           MNAR_workload = "Workload complaints\nget written (content)")
INK <- "#191919"; INK_2 <- "#666666"; GRID <- "#e6e6e6"; ZERO <- "#3d3d3d"

theme_study <- theme_minimal(base_size = 11) +
  theme(text = element_text(colour = INK), axis.text = element_text(colour = INK_2),
        panel.grid.minor = element_blank(), panel.grid.major = element_line(colour = GRID, linewidth = 0.3),
        strip.text = element_text(face = "bold", colour = INK, size = 9.5),
        plot.title = element_text(face = "bold", size = 13), plot.subtitle = element_text(colour = INK_2),
        legend.position = "top", legend.title = element_blank(), plot.background = element_rect(fill = "white", colour = NA))

# ---- Bias ---------------------------------------------------------------------
point_methods <- c(commenters_only = "Commenters only", ipw_bootstrap = "Weighting (IPW)",
                   aipw_bootstrap = "Doubly robust (AIPW)", mi_cluster = "Multiple imputation")
bias <- s %>% filter(method %in% names(point_methods)) %>%
  mutate(method = factor(point_methods[method], levels = point_methods),
         estimand = factor(ESTIMANDS[estimand], levels = ESTIMANDS),
         mechanism = factor(MECHS[mechanism], levels = MECHS),
         rate = 100 * rate)
# Grayscale: methods differ by shade, marker, and line type
cols <- c("Commenters only" = "#a6a6a6", "Weighting (IPW)" = "#000000",
          "Doubly robust (AIPW)" = "#4d4d4d", "Multiple imputation" = "#7a7a7a")
shapes <- c("Commenters only" = 15, "Weighting (IPW)" = 16, "Doubly robust (AIPW)" = 2, "Multiple imputation" = 5)
ltys <- c("Commenters only" = "solid", "Weighting (IPW)" = "solid",
          "Doubly robust (AIPW)" = "dashed", "Multiple imputation" = "dotted")

p_bias <- ggplot(bias, aes(rate, bias, colour = method, shape = method, linetype = method)) +
  geom_hline(yintercept = 0, linetype = "dashed", colour = ZERO, linewidth = 0.4) +
  geom_line(linewidth = 0.8) + geom_point(size = 2.6, stroke = 1) +
  facet_grid(estimand ~ mechanism, scales = "free_y") +
  scale_colour_manual(values = cols) + scale_shape_manual(values = shapes) +
  scale_linetype_manual(values = ltys) +
  scale_x_continuous(breaks = c(30, 50, 80), labels = function(x) paste0(x, "%")) +
  labs(title = "Ratings correct the bias only when they capture why comments go missing",
       subtitle = "Bias by why comments are missing and the share of students who skip the comment (500 replications per condition)",
       x = "Students who skip the comment", y = "Bias (estimate minus population value)") +
  theme_study
ggsave("figures/bias.png", p_bias, width = 11, height = 7.2, dpi = 200)

# ---- Coverage: naive vs cluster-aware intervals -------------------------------
pairs <- tibble::tribble(
  ~method,          ~family,                 ~interval,
  "ipw_naive",      "Weighting (IPW)",       "Naive",
  "ipw_bootstrap",  "Weighting (IPW)",       "Cluster-aware",
  "aipw_naive",     "Doubly robust (AIPW)",  "Naive",
  "aipw_bootstrap", "Doubly robust (AIPW)",  "Cluster-aware",
  "mi_naive",       "Multiple imputation",   "Naive",
  "mi_cluster",     "Multiple imputation",   "Cluster-aware")
ROW_LABELS <- c(mean_tone = "Mean\ncomment tone", pct_workload = "Share mentioning\nworkload",
                slope_tone_difficulty = "Slope of tone\non difficulty")
cov <- s %>% filter(mechanism == "MAR_rating") %>% inner_join(pairs, by = "method") %>%
  mutate(family = factor(family, levels = unique(pairs$family)),
         interval = factor(interval, levels = c("Naive", "Cluster-aware")),
         estimand = factor(ROW_LABELS[estimand], levels = ROW_LABELS),
         rate = factor(paste0(100 * rate, "% of students skip"), levels = paste0(c(30, 50, 80), "% of students skip")))

p_cov <- ggplot(cov, aes(coverage, family)) +
  geom_vline(xintercept = 0.95, linetype = "dashed", colour = ZERO, linewidth = 0.4) +
  geom_line(aes(group = family), colour = "#cfcfcf", linewidth = 0.8) +
  geom_point(aes(colour = interval, shape = interval), size = 2.8, stroke = 1) +
  facet_grid(estimand ~ rate) +
  scale_colour_manual(values = c(Naive = "#8c8c8c", `Cluster-aware` = "#000000")) +
  scale_shape_manual(values = c(Naive = 0, `Cluster-aware` = 16)) +
  scale_x_continuous(limits = c(0.6, 1), breaks = c(0.6, 0.8, 0.95), labels = c(".60", ".80", ".95")) +
  labs(title = "Intervals that ignore professors are too narrow",
       subtitle = paste0("Coverage of 95% intervals when satisfied students skip the comment, a case the corrections fix.\n",
                        "Cluster-aware: cluster bootstrap (IPW, AIPW) or imputation with professor-level means (MI)"),
       x = "Coverage of 95% intervals", y = NULL) +
  theme_study + theme(strip.text.y = element_text(angle = 0, hjust = 0))
ggsave("figures/coverage.png", p_cov, width = 10.5, height = 6, dpi = 200)
cat("Wrote figures/bias.png and figures/coverage.png\n")
