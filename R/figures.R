# Static figures for the README and report. Palette: the first three slots of a
# colour-vision-deficiency-validated categorical palette; text in neutral inks.

PAL <- c(blue = "#257de0", orange = "#f47230", aqua = "#00b894")
INK <- c(primary = "#191919", secondary = "#666666", grid = "#e6e6e6", band = "#f1f1f1")

theme_imm <- function() {
  ggplot2::theme_minimal(base_size = 11) +
    ggplot2::theme(
      text = ggplot2::element_text(colour = INK[["primary"]]),
      axis.text = ggplot2::element_text(colour = INK[["secondary"]]),
      plot.title = ggplot2::element_text(face = "bold", size = 12.5),
      plot.subtitle = ggplot2::element_text(colour = INK[["secondary"]], size = 10),
      plot.caption = ggplot2::element_text(colour = INK[["secondary"]], size = 8.5, hjust = 0),
      panel.grid.minor = ggplot2::element_blank(),
      panel.grid.major = ggplot2::element_line(colour = INK[["grid"]], linewidth = 0.4),
      legend.position = "top", legend.justification = "left",
      plot.title.position = "plot", plot.caption.position = "plot"
    )
}

save_fig <- function(p, name, w = 8, h = 4.6) {
  dir.create(path_in("outputs", "figures"), recursive = TRUE, showWarnings = FALSE)
  ggplot2::ggsave(path_in("outputs", "figures", paste0(name, ".png")), p, width = w, height = h,
                  dpi = 150, bg = "white")
}

fig_coverage_trend <- function(cov) {
  m <- coverage_by(cov, "birth_month")
  m$birth_month <- as.Date(m$birth_month)
  m <- m[order(m$birth_month), ]
  # cohorts whose 2-18 month visits overlapped the disruption window
  band <- data.frame(xmin = add_months(PANDEMIC_START, -18), xmax = add_months(PANDEMIC_END, -2))
  ggplot2::ggplot(m, ggplot2::aes(birth_month, coverage)) +
    ggplot2::geom_rect(data = band, inherit.aes = FALSE,
                       ggplot2::aes(xmin = xmin, xmax = xmax, ymin = -Inf, ymax = Inf),
                       fill = INK[["band"]]) +
    ggplot2::annotate("text", x = band$xmin + 15, y = 0.785, hjust = 0, size = 3.2,
                      colour = INK[["secondary"]],
                      label = "Routine visits fell in the\npandemic disruption window") +
    ggplot2::geom_ribbon(ggplot2::aes(ymin = lcl, ymax = ucl), fill = PAL[["blue"]], alpha = 0.15) +
    ggplot2::geom_line(colour = PAL[["blue"]], linewidth = 0.8) +
    ggplot2::scale_y_continuous(labels = scales::percent_format(1), limits = c(0.55, 0.82)) +
    ggplot2::scale_x_date(date_breaks = "1 year", date_labels = "%Y") +
    ggplot2::labs(title = "Up to date at 24 months, by birth month",
                  subtitle = "All five antigen series complete before the second birthday. Band: exact 95% CI.",
                  x = "Birth month", y = NULL,
                  caption = sprintf("Source: synthetic immunization registry, %s children assessed.", format(sum(cov$excluded == 0), big.mark = ","))) +
    theme_imm()
}

fig_area_funnel <- function(cov) {
  a <- coverage_by(cov[cov$dob >= SURVEY_FRAME_START - 365 * 2, ], "area_code")
  a <- a[a$area_code != "NA", ]
  p0 <- sum(a$utd) / sum(a$n)
  nn <- seq(min(a$n) * 0.8, max(a$n) * 1.1, length.out = 200)
  lim <- data.frame(n = nn, l95 = p0 - 1.96 * sqrt(p0 * (1 - p0) / nn),
                    u95 = p0 + 1.96 * sqrt(p0 * (1 - p0) / nn),
                    l998 = p0 - 3.09 * sqrt(p0 * (1 - p0) / nn),
                    u998 = p0 + 3.09 * sqrt(p0 * (1 - p0) / nn))
  a$low <- a$coverage < p0 - 3.09 * sqrt(p0 * (1 - p0) / a$n)
  ggplot2::ggplot(a, ggplot2::aes(n, coverage)) +
    ggplot2::geom_hline(yintercept = p0, colour = INK[["secondary"]], linewidth = 0.4) +
    ggplot2::geom_line(data = lim, ggplot2::aes(n, l95), linetype = "dashed", colour = INK[["secondary"]]) +
    ggplot2::geom_line(data = lim, ggplot2::aes(n, u95), linetype = "dashed", colour = INK[["secondary"]]) +
    ggplot2::geom_line(data = lim, ggplot2::aes(n, l998), colour = INK[["secondary"]]) +
    ggplot2::geom_line(data = lim, ggplot2::aes(n, u998), colour = INK[["secondary"]]) +
    ggplot2::geom_point(ggplot2::aes(fill = low), shape = 21, size = 3, colour = "white", stroke = 0.6) +
    ggplot2::geom_text(data = a[a$low & (a$coverage < 0.55 | a$n > 900), ], ggplot2::aes(label = area_code), hjust = -0.25, size = 3.1,
                       colour = INK[["primary"]]) +
    ggplot2::scale_fill_manual(values = c(`FALSE` = PAL[["blue"]], `TRUE` = PAL[["orange"]]),
                               labels = c("Within limits", "Below 99.8% limit"), name = NULL) +
    ggplot2::scale_y_continuous(labels = scales::percent_format(1)) +
    ggplot2::labs(title = "Local-area coverage against binomial funnel limits",
                  subtitle = sprintf("Children born Dec 2022 - Nov 2024. Dashed: 95%%, solid: 99.8%% limits. %d of %d areas fall below the 99.8%% limit.",
                                     sum(a$low), nrow(a)),
                  x = "Children assessed", y = "Up to date at 24 months") +
    theme_imm()
}

fig_program <- function(pe, truth_att) {
  es <- pe$event_study
  es$post <- es$period >= "2023H1"
  es$x <- seq_len(nrow(es))
  cut_x <- min(es$x[es$post]) - 0.5
  ggplot2::ggplot(es, ggplot2::aes(x, difference)) +
    ggplot2::geom_hline(yintercept = 0, colour = INK[["secondary"]], linewidth = 0.4) +
    ggplot2::geom_vline(xintercept = cut_x, colour = INK[["secondary"]], linetype = "dashed") +
    ggplot2::annotate("text", x = cut_x + 0.1, y = 0.085, hjust = 0, size = 3.2, colour = INK[["secondary"]],
                      label = "Reminder-recall starts\n(children born from Jan 2023)") +
    ggplot2::geom_line(colour = PAL[["blue"]], linewidth = 0.8) +
    ggplot2::geom_point(ggplot2::aes(fill = post), shape = 21, size = 3, colour = "white", stroke = 0.6) +
    ggplot2::scale_fill_manual(values = c(`FALSE` = PAL[["blue"]], `TRUE` = PAL[["orange"]]), guide = "none") +
    ggplot2::scale_x_continuous(breaks = es$x, labels = es$period) +
    ggplot2::scale_y_continuous(labels = function(x) paste0(ifelse(x > 0, "+", ""), round(100 * x), " pp"),
                                limits = c(-0.03, 0.1)) +
    ggplot2::labs(title = "Program areas vs comparison areas: gap in coverage at 24 months",
                  subtitle = sprintf("Two-way fixed-effects DiD: +%.1f pp (95%% CI %.1f to %.1f). Simulated true effect: +%.1f pp.",
                                     pe$att_pp, pe$lcl_pp, pe$ucl_pp, truth_att),
                  x = "Birth half-year", y = "Program minus comparison") +
    theme_imm()
}

fig_weighting <- function(bias) {
  b <- bias
  long <- rbind(
    data.frame(zone = b$zone_code, est = b$unweighted, kind = "Unweighted"),
    data.frame(zone = b$zone_code, est = b$raked, kind = "Raked to registry"),
    data.frame(zone = b$zone_code, est = b$truth, kind = "Population truth")
  )
  long$kind <- factor(long$kind, c("Unweighted", "Raked to registry", "Population truth"))
  long$zone <- factor(long$zone, rev(b$zone_code))
  ci <- data.frame(zone = factor(b$zone_code, rev(b$zone_code)), lcl = b$lcl, ucl = b$ucl)
  ggplot2::ggplot(long, ggplot2::aes(est, zone)) +
    ggplot2::geom_segment(data = ci, ggplot2::aes(x = lcl, xend = ucl, y = zone, yend = zone),
                          inherit.aes = FALSE, colour = PAL[["orange"]], alpha = 0.35, linewidth = 2.2) +
    ggplot2::geom_point(ggplot2::aes(fill = kind, shape = kind), size = 3, colour = "white", stroke = 0.6) +
    ggplot2::scale_fill_manual(values = c(PAL[["blue"]], PAL[["orange"]], INK[["primary"]]), name = NULL) +
    ggplot2::scale_shape_manual(values = c(21, 21, 23), name = NULL) +
    ggplot2::scale_x_continuous(labels = scales::percent_format(1)) +
    ggplot2::labs(title = "Vaccine hesitancy among parents, by zone",
                  subtitle = "Raking to registry vaccination status corrects most of the non-response bias. Bar: 95% bootstrap CI.",
                  x = "Parents hesitant (confidence score > 50)", y = NULL) +
    theme_imm()
}

fig_small_area <- function(sa) {
  a <- sa$areas
  a <- a[order(a$truth), ]
  a$area_code <- factor(a$area_code, a$area_code)
  long <- rbind(data.frame(area = a$area_code, est = a$direct, kind = "Direct survey estimate"),
                data.frame(area = a$area_code, est = a$eblup, kind = "Fay-Herriot EBLUP"),
                data.frame(area = a$area_code, est = a$truth, kind = "Population truth"))
  long$kind <- factor(long$kind, c("Direct survey estimate", "Fay-Herriot EBLUP", "Population truth"))
  ggplot2::ggplot(long, ggplot2::aes(est, area)) +
    ggplot2::geom_point(ggplot2::aes(fill = kind, shape = kind), size = 2.6, colour = "white", stroke = 0.5) +
    ggplot2::scale_fill_manual(values = c(PAL[["blue"]], PAL[["orange"]], INK[["primary"]]), name = NULL) +
    ggplot2::scale_shape_manual(values = c(21, 21, 23), name = NULL) +
    ggplot2::scale_x_continuous(labels = scales::percent_format(1)) +
    ggplot2::labs(title = "Hesitancy for 30 local areas: borrowing strength from the registry",
                  subtitle = sprintf("RMSE against truth: direct %.1f pp, EBLUP %.1f pp. Covariates: zero-dose rate and coverage.",
                                     100 * sa$rmse_direct, 100 * sa$rmse_eblup),
                  x = "Parents hesitant", y = NULL) +
    theme_imm() + ggplot2::theme(axis.text.y = ggplot2::element_text(size = 7.5))
}

fig_model <- function(m) {
  lab <- c(conf10 = "Hesitancy score (+10 points)", access10 = "Access barrier score (+10 points)",
           income_low = "Household income, lowest two quintiles", newcomer_y = "Newcomer to Canada",
           rural = "Rural area")
  m <- m[m$term != "(Intercept)", ]
  m$label <- factor(lab[m$term], rev(lab))
  ggplot2::ggplot(m, ggplot2::aes(or, label)) +
    ggplot2::geom_vline(xintercept = 1, colour = INK[["secondary"]], linewidth = 0.4) +
    ggplot2::geom_segment(ggplot2::aes(x = or_lcl, xend = or_ucl, yend = label), colour = PAL[["blue"]],
                          linewidth = 0.8) +
    ggplot2::geom_point(shape = 21, size = 3, fill = PAL[["blue"]], colour = "white", stroke = 0.6) +
    ggplot2::scale_x_log10() +
    ggplot2::labs(title = "What predicts being up to date at 24 months?",
                  subtitle = "Survey-weighted logistic regression (raked weights, bootstrap variance). Odds ratios, 95% CI.",
                  x = "Odds ratio (log scale)", y = NULL) +
    theme_imm()
}
