# =============================================================================
# 15 - Figures: the forums around Reddit's For You feed, and 2026 against 2025 (from 14_feed_change.py). Tentative.
#
#   source("scripts/15_feed_figures.R")                 # in RStudio, from the .Rproj
#   Rscript scripts/15_feed_figures.R --config config/paths.yaml
#
#   Y1a-c  daily series, 7-day averages, with the same days a year earlier (dashed), one figure per measure, the three
#          forums side by side on one scale: Y1a newcomers, Y1b people posting or commenting, Y1c share of activity
#          by people who joined in the last 30 days. First reports of the tabs (6 Sep) and the announcement (28 Oct)
#   Y2     (table only) monthly measures, 2026 against the same months of 2025: Y2_monthly_table.csv
#   Y4     sociograms coloured by status (new, joined in the previous 3 months, earlier), same sampling rule in each
#          panel: Y4_quarterly_<forum> (each full quarter from the first analysed, then the latest month; forums run
#          by quarter in 14) and Y4_monthly_<forum> (every month analysed)
#   Y4c    sociograms by main community (share of activity here), 2025 above 2026, the months present in both years
#   Y5     where commenters are most active outside the forum (home community), every month analysed
#
# Aggregates come from outputs/feed/; the sociogram samples (pseudonymous) from work_root/networks/feed/.
# Figures go to outputs/figures/feed/<run id>/ with a data CSV for each (none for the sociograms).
# Packages: install.packages(c("ggplot2", "dplyr", "tidyr", "readr", "scales", "yaml", "igraph"))
# =============================================================================

suppressPackageStartupMessages({
  library(ggplot2); library(dplyr); library(tidyr); library(readr); library(scales); library(yaml); library(igraph)
})
source("scripts/home_groups.R")

args <- commandArgs(trailingOnly = TRUE)
cfg_path <- if ("--config" %in% args) args[match("--config", args) + 1] else "config/paths.yaml"
paths <- yaml::read_yaml(cfg_path)
outputs <- if (is.null(paths$outputs_root)) "outputs" else paths$outputs_root
fd <- file.path(outputs, "feed"); smp <- file.path(paths$work_root, "networks", "feed")
out <- file.path(outputs, "figures", "feed", format(Sys.time(), "%Y%m%d_%H%M%S"))
dir.create(out, recursive = TRUE, showWarnings = FALSE)

jsonlite_ok <- requireNamespace("jsonlite", quietly = TRUE)
ev <- if (jsonlite_ok && file.exists(file.path(fd, "run_info.json"))) jsonlite::fromJSON(file.path(fd, "run_info.json"))$events else NULL
if (is.null(ev)) ev <- list("2026-09-06" = "First reports of For You tabs", "2026-10-28" = "For You announced")
EVENTS <- data.frame(date = as.Date(names(ev)), label = unlist(ev))
EVENT <- max(EVENTS$date)
YEAR_LT <- c("2025" = "22", "2026" = "solid")
FORUMS <- c("antiai", "accelerate", "technology")
FORUM_COLS <- c("r/antiai" = "#882255", "r/accelerate" = "#DDAA33", "r/technology" = "#4477AA")
STATUS_COLS <- c("New this month" = "#E07B39", "New this quarter" = "#E07B39", "Joined in the previous 3 months" = "#F2C185",
                 "Earlier" = "#4477AA")
NO_TABLES <- "Unknown (02's user tables end earlier)"
SOURCE <- paste("Source: Reddit (Arctic Shift archive); pseudonymous, aggregates only. For You feed announced",
                format(EVENT, "%d %b %Y"), "and rolled out over the following weeks; users reported the tabs from",
                format(min(EVENTS$date), "%d %b %Y. Descriptive and tentative."))

theme_memo <- function(base = 11) {
  theme_minimal(base_size = base) +
    theme(plot.title = element_text(face = "bold", size = base + 1.5), plot.subtitle = element_text(colour = "grey30"),
          plot.caption = element_text(colour = "grey45", size = base - 3, hjust = 0),
          plot.title.position = "plot", plot.caption.position = "plot",
          axis.line = element_line(colour = "black", linewidth = 0.4), axis.ticks = element_line(colour = "black", linewidth = 0.4),
          panel.grid = element_blank(), strip.text = element_text(face = "bold", hjust = 0), plot.margin = margin(6, 24, 6, 6))
}
save_fig <- function(p, name, w = 10, h = 6, data = NULL) {
  ggsave(file.path(out, paste0(name, ".png")), p, width = w, height = h, dpi = 300, bg = "white")
  if (!is.null(data)) write_csv(data, file.path(out, paste0(name, "_data.csv")))
  cat("  ", name, "\n")
}
rd <- function(f) { p <- file.path(fd, f); if (file.exists(p)) read_csv(p, show_col_types = FALSE) else { cat("  missing", f, "\n"); NULL } }
cap <- function(x) wrap_format(170)(x)
roll7 <- function(x) as.numeric(stats::filter(x, rep(1 / 7, 7), sides = 1))
event_line <- function() list(geom_vline(data = EVENTS, aes(xintercept = date), colour = "grey20", linetype = 2),
                              geom_text(data = EVENTS, aes(x = date, y = Inf, label = paste0(label, " ")), inherit.aes = FALSE,
                                        hjust = 1, vjust = 1.3, size = 2.6))
MONTHS <- month.abb
cat("Figures to", out, "\n")

# ---- Y1 daily series: one figure per measure, forums side by side on one scale
dy <- rd("daily.csv")
if (!is.null(dy) && nrow(dy)) {
  d <- dy |> mutate(date = as.Date(date), forum = factor(paste0("r/", forum), levels = names(FORUM_COLS))) |>
    arrange(forum, series, date) |> group_by(forum, series) |>
    mutate(new_users_7d = roll7(new_users), users_7d = roll7(users),
           joined30_7d = roll7(items_by_joined_30d) / roll7(items)) |> ungroup()
  y1 <- list(list(col = "new_users_7d", file = "Y1a_daily_newcomers", title = "Newcomers around the For You feed",
                  y = "New posters and commenters per day", lab = label_comma(), note = "New = first post or comment ever in the forum."),
             list(col = "users_7d", file = "Y1b_daily_users", title = "People posting or commenting around the For You feed",
                  y = "People posting or commenting per day", lab = label_comma(), note = ""),
             list(col = "joined30_7d", file = "Y1c_daily_joined_30d", title = "Activity by recent arrivals around the For You feed",
                  y = "Share of posts and comments by people\nwho joined in the last 30 days", lab = label_percent(), note = ""))
  for (v in y1) {
    dv <- d |> filter(!is.na(.data[[v$col]]))
    if (!nrow(dv)) next
    p <- ggplot(dv, aes(date, .data[[v$col]], colour = forum, linetype = series)) + event_line() +
      geom_line(linewidth = 0.8) + facet_wrap(~forum, nrow = 1) +
      scale_colour_manual(values = FORUM_COLS, guide = "none") +
      scale_linetype_manual(values = c("this year" = "solid", "a year earlier" = "22"), name = NULL) +
      scale_x_date(date_breaks = "1 month", date_labels = "%b", expand = expansion(mult = c(0.02, 0.02))) +
      scale_y_continuous(labels = v$lab, limits = c(0, NA), expand = expansion(mult = c(0, 0.12))) +
      labs(title = v$title,
           subtitle = "7-day averages. Dashed: the same days a year earlier (aligned by weekday), for the usual seasonal pattern",
           x = NULL, y = v$y, caption = cap(paste(SOURCE, v$note))) +
      theme_memo(10) + theme(legend.position = "top", panel.spacing = unit(16, "pt"))
    save_fig(p, v$file, w = 13, h = 4.6, data = dv |> select(forum, series, date, actual_date, value = all_of(v$col)) |>
               mutate(date = as.character(date)))
  }
}

# ---- Y2 monthly measures as a table: the same months of 2025 and 2026 side by side
mo <- rd("monthly.csv")
if (!is.null(mo) && nrow(mo)) {
  lab <- c(users = "Users", new_users_share = "Share of users new that month", items_by_new_share = "Share of activity by new users",
           mainly_here_share = "Share for whom the forum is over half their activity", only_here_share = "Share active only here (in the sample)",
           top1pct_items_share = "Share of activity by the top 1%", mean_degree = "Mean ties per active user",
           largest_component_share = "Share of active users in the largest component", transitivity = "Clustering (transitivity)",
           assortativity_status = "Assortativity by status (new / recent / earlier)", assortativity_home = "Assortativity by home community")
  d <- mo |> pivot_longer(any_of(names(lab)), names_to = "measure") |>
    mutate(measure = factor(lab[measure], levels = lab), mon = MONTHS[month_of_year]) |>
    select(forum, measure, month_of_year, mon, year, value) |>
    pivot_wider(names_from = year, values_from = value, names_prefix = "y")
  if (all(c("y2025", "y2026") %in% names(d))) {
    d <- d |> filter(!is.na(y2025), !is.na(y2026)) |> mutate(change = y2026 - y2025) |>
      arrange(forum, measure, month_of_year) |> select(forum, measure, month = mon, `2025` = y2025, `2026` = y2026, change)
    write_csv(d, file.path(out, "Y2_monthly_table.csv")); cat("   Y2_monthly_table.csv\n")
  }
}

# ---- sociogram helpers
read_sample <- function(f, lab) {
  fl <- file.path(smp, sprintf("%s_%s_sample_edges.csv.gz", f, lab))
  if (!file.exists(fl)) return(NULL)
  e <- read.csv(gzfile(fl), colClasses = c(user_a = "character", user_b = "character"))
  v <- read.csv(gzfile(sub("_edges", "_nodes", fl)), colClasses = c(user = "character"))
  if (nrow(e) == 0) return(NULL)
  g <- graph_from_data_frame(e, directed = FALSE, vertices = v)
  g <- delete_vertices(g, degree(g) == 0)
  set.seed(7847)
  lay <- scale(layout_with_fr(g, weights = E(g)$weight_frac / max(E(g)$weight_frac)))   # comparable panel extents
  P <- data.frame(user = V(g)$name, x = lay[, 1], y = lay[, 2], items = pmax(1, V(g)$items), status = V(g)$status,
                  forum_share = if (is.null(V(g)$forum_share)) NA_real_ else V(g)$forum_share, home_raw = V(g)$home)
  el <- igraph::as_data_frame(g, what = "edges")
  el <- el[el$weight_frac >= quantile(el$weight_frac, 0.8), ]
  S <- data.frame(x = P$x[match(el$from, P$user)], y = P$y[match(el$from, P$user)],
                  xend = P$x[match(el$to, P$user)], yend = P$y[match(el$to, P$user)])
  list(P = P, S = S, new = mean(grepl("^New", P$status)))
}
period_name <- function(lab) ifelse(grepl("Q", lab), sub("^([0-9]{4})Q([1-4])$", "Q\\2 \\1", lab),
                                    format(as.Date(paste0(lab, "-01")), "%b %Y"))
draw_grid <- function(panels, f, col, cols, legend_name, title, subtitle, file, ncol, size_lab) {
  P <- bind_rows(lapply(names(panels), function(k) cbind(panels[[k]]$P, panel = k)))
  S <- bind_rows(lapply(names(panels), function(k) cbind(panels[[k]]$S, panel = k)))
  P$panel <- factor(P$panel, levels = names(panels)); S$panel <- factor(S$panel, levels = names(panels))
  P <- P[order(grepl("^New", P$status)), ]
  p <- ggplot() +
    geom_segment(data = S, aes(x, y, xend = xend, yend = yend), colour = "grey55", alpha = 0.12, linewidth = 0.2) +
    geom_point(data = P, aes(x, y, fill = .data[[col]], size = items), shape = 21, colour = "white", stroke = 0.25) +
    facet_wrap(~panel, ncol = ncol) +
    scale_fill_manual(values = cols, name = legend_name, drop = TRUE, na.value = "#CCCCCC") +
    scale_size(trans = "log10", range = c(0.6, 4.5), name = size_lab) +
    guides(fill = guide_legend(override.aes = list(size = 4), order = 1),
           size = guide_legend(override.aes = list(fill = "grey60"), order = 2)) +
    labs(title = title, subtitle = subtitle,
         caption = cap(paste("Each point is one pseudonymous user; no users are identified. Each panel: the 150 active users (3+ posts and comments)",
                             "with most ties and a random sample of the rest, up to 300; panels from a larger forum look looser at the same sample size.",
                             "Ties: comments in the same threads (fractional weights); strongest 20% drawn.", SOURCE))) +
    theme_void() + theme(legend.position = "bottom", strip.text = element_text(face = "bold", size = 9),
                         plot.title = element_text(face = "bold"), plot.subtitle = element_text(colour = "grey30", size = 9),
                         plot.caption = element_text(colour = "grey45", hjust = 0, size = 8))
  nr <- ceiling(length(panels) / ncol)
  ggsave(file.path(out, paste0(file, ".png")), p, width = 3.6 * ncol + 1, height = 3.6 * nr + 2.2, dpi = 200, bg = "white")
  cat("   ", file, "\n", sep = "")
}

# ---- Y4 sociograms coloured by status: by quarter (then the latest month), and by month
for (f in FORUMS) {
  mfiles <- list.files(smp, pattern = sprintf("^%s_[0-9]{4}-[0-9]{2}_sample_edges\\.csv\\.gz$", f))
  qfiles <- list.files(smp, pattern = sprintf("^%s_[0-9]{4}Q[1-4]_sample_edges\\.csv\\.gz$", f))
  mlabs <- sort(sub(sprintf("^%s_(.*)_sample_edges.*$", f), "\\1", mfiles))
  qlabs <- sort(sub(sprintf("^%s_(.*)_sample_edges.*$", f), "\\1", qfiles))
  panel_lab <- function(lab, x) sprintf("%s: %.0f%% new", period_name(lab), 100 * x$new)
  if (length(qlabs)) {
    panels <- list()
    for (q in qlabs) { x <- read_sample(f, q); if (!is.null(x)) panels[[panel_lab(q, x)]] <- x }
    last_q_end <- max(as.Date(paste0(substr(qlabs, 1, 4), "-", sprintf("%02d", as.integer(substr(qlabs, 6, 6)) * 3), "-01")))
    late <- mlabs[as.Date(paste0(mlabs, "-01")) > last_q_end]
    for (m in late) { x <- read_sample(f, m); if (!is.null(x)) panels[[paste(panel_lab(m, x), "(month)")]] <- x }
    NEW_P <- "New that quarter (or month)"
    panels <- lapply(panels, function(x) { x$P$status[grepl("^New", x$P$status)] <- NEW_P; x })
    if (length(panels))
      draw_grid(panels, f, "status", c(setNames(STATUS_COLS[["New this month"]], NEW_P), STATUS_COLS[3:4]), NULL,
                sprintf("r/%s thread co-participation by quarter: who is new", f),
                "Each quarter's threads, then the latest month on its own. New: first post or comment in the forum that quarter (or month)",
                paste0("Y4_quarterly_", f), ncol = min(4, length(panels)), size_lab = "Posts and comments\nin the period")
  }
  if (length(mlabs)) {
    panels <- list()
    for (m in mlabs) { x <- read_sample(f, m); if (!is.null(x)) panels[[panel_lab(m, x)]] <- x }
    if (length(panels))
      draw_grid(panels, f, "status", STATUS_COLS, NULL, sprintf("r/%s thread co-participation by month: who is new", f),
                "Each month's threads. New: first post or comment in the forum that month",
                paste0("Y4_monthly_", f), ncol = min(6, length(panels)), size_lab = "Posts and comments\nthat month")
  }
  # ---- Y4c by main community, 2025 above 2026, the months present in both years
  mm <- substr(mlabs, 6, 7)
  both <- intersect(mm[substr(mlabs, 1, 4) == "2025"], mm[substr(mlabs, 1, 4) == "2026"])
  if (length(both)) {
    panels <- list()
    for (y in c("2025", "2026")) for (m in both) {
      lab <- paste0(y, "-", m); x <- read_sample(f, lab)
      if (!is.null(x)) {
        x$P$share_band <- share_band(x$P$forum_share, na_label = NO_TABLES)
        panels[[format(as.Date(paste0(lab, "-01")), "%b %Y")]] <- x
      }
    }
    if (length(panels))
      draw_grid(panels, f, "share_band", c(SHARE_COLS, setNames("#F0F0F0", NO_TABLES)), sprintf("Activity in r/%s (3 months)", f),
                sprintf("r/%s thread co-participation, 2025 above 2026: is this their main community?", f),
                "Share of each user's posts and comments in the 150 subreddits that are in the forum, over the 3 months up to each month",
                paste0("Y4c_sociogram_share_", f), ncol = length(both), size_lab = "Posts and comments\nthat month")
  }
}

# ---- Y5 home composition, every month analysed
cp <- rd("composition.csv")
if (!is.null(cp) && nrow(cp)) {
  d <- cp |> group_by(forum, month, home) |> summarise(share = sum(share_of_users), .groups = "drop") |>
    mutate(date = as.Date(paste0(month, "-01")), forum = factor(paste0("r/", forum), levels = names(FORUM_COLS)))
  cols <- c("AI communities" = "#882255", HOME_BASE_COLS, setNames("#F0F0F0", NO_TABLES))
  cols <- cols[!names(cols) %in% c("Politics: left", "Politics: right", "Politics: non-partisan")]
  d$home <- factor(d$home, levels = names(cols))
  p <- ggplot(d, aes(date, share, fill = home)) + geom_col(width = 25) + facet_wrap(~forum, nrow = 1) +
    geom_vline(data = EVENTS, aes(xintercept = date), colour = "grey20", linetype = 2) +
    scale_x_date(date_breaks = "3 months", date_labels = "%b\n%Y", expand = expansion(mult = 0.01)) +
    scale_y_continuous(labels = percent, expand = c(0, 0)) + scale_fill_manual(values = cols, name = NULL, drop = TRUE) +
    labs(title = "Where commenters are most active outside the forum, month by month",
         subtitle = "Share of each month's posters and commenters by home community (most active outside the forum over the 3 months up to that month). Dashed: first reports of the tabs and the announcement",
         x = NULL, y = "Share of users", caption = cap(SOURCE)) +
    theme_memo(10) + theme(legend.position = "right", panel.spacing = unit(16, "pt"))
  save_fig(p, "Y5_home_composition", w = 14, h = 5.2, data = d |> select(-date))
}
cat("Done:", out, "\n")
