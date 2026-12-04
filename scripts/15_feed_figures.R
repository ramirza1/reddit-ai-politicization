# =============================================================================
# 15 - Figures: the forums around Reddit's For You feed, and 2026 against 2025 (from 14_feed_change.py). Tentative.
#
#   source("scripts/15_feed_figures.R")                 # in RStudio, from the .Rproj
#   Rscript scripts/15_feed_figures.R --config config/paths.yaml
#
#   Y1  daily newcomers and the share of activity by people who joined in the last 30 days, 7-day averages,
#       with the same days a year earlier (dashed); first reports of the tabs (6 Sep) and the announcement (28 Oct)
#   Y2  monthly measures, 2026 against the same months of 2025: newcomers, consolidation (mainly / only here),
#       concentration, network shape, mixing by status and home
#   Y3  how new users mix: ties between new / recent / earlier users, observed vs expected, by month and year
#   Y4  sociograms by month, 2025 above 2026 (same sampling rule each month), coloured by status (new this month,
#       joined in the previous 3 months, earlier); Y4b by home community; Y4c by main community (share here)
#   Y5  where commenters are most active outside the forum (home community), by month, 2025 vs 2026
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
STATUS_COLS <- c("New this month" = "#E07B39", "Joined in the previous 3 months" = "#F2C185", "Earlier" = "#4477AA")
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
                              geom_text(data = EVENTS, aes(x = date, y = Inf, label = paste0(" ", label)), inherit.aes = FALSE,
                                        hjust = 0, vjust = 1.3, size = 2.6))
MONTHS <- month.abb
cat("Figures to", out, "\n")

# ---- Y1 daily series
dy <- rd("daily.csv")
if (!is.null(dy) && nrow(dy)) {
  d <- dy |> mutate(date = as.Date(date), forum = factor(paste0("r/", forum), levels = names(FORUM_COLS))) |>
    arrange(forum, series, date) |> group_by(forum, series) |>
    mutate(new_users_7d = roll7(new_users), users_7d = roll7(users),
           joined30_7d = roll7(items_by_joined_30d) / roll7(items)) |> ungroup()
  long <- d |> select(forum, series, date, `New posters and commenters per day` = new_users_7d,
                      `People posting or commenting per day` = users_7d,
                      `Share of activity by people who joined in the last 30 days` = joined30_7d) |>
    pivot_longer(-c(forum, series, date), names_to = "measure") |> filter(!is.na(value))
  p <- ggplot(long, aes(date, value, colour = forum, linetype = series)) + event_line() +
    geom_line(linewidth = 0.8) + facet_grid(measure ~ forum, scales = "free_y", labeller = label_wrap_gen(28)) +
    scale_colour_manual(values = FORUM_COLS, guide = "none") +
    scale_linetype_manual(values = c("this year" = "solid", "a year earlier" = "22"), name = NULL) +
    scale_x_date(date_breaks = "1 month", date_labels = "%b") + scale_y_continuous(labels = label_comma(accuracy = 0.01)) +
    labs(title = "Newcomers around the For You feed",
         subtitle = "7-day averages. Dashed: the same days a year earlier (aligned by weekday), for the usual seasonal pattern",
         x = NULL, y = NULL, caption = cap(paste(SOURCE, "New = first post or comment ever in the forum."))) +
    theme_memo(10) + theme(legend.position = "top", panel.spacing = unit(12, "pt"))
  save_fig(p, "Y1_daily_newcomers", w = 13, h = 8.5, data = d |> select(-date) |> mutate(date = as.character(d$date)))
}

# ---- Y2 monthly measures, 2026 vs 2025
mo <- rd("monthly.csv")
if (!is.null(mo) && nrow(mo)) {
  lab <- c(new_users_share = "Share of users new that month", items_by_new_share = "Share of activity by new users",
           mainly_here_share = "Share for whom the forum is over half their activity", only_here_share = "Share active only here (in the sample)",
           top1pct_items_share = "Share of activity by the top 1%", mean_degree = "Mean ties per active user",
           largest_component_share = "Share of active users in the largest component", transitivity = "Clustering (transitivity)",
           assortativity_status = "Assortativity by status (new / recent / earlier)", assortativity_home = "Assortativity by home community")
  d <- mo |> mutate(mon = factor(MONTHS[month_of_year], levels = MONTHS), year = factor(year),
                    forum = factor(paste0("r/", forum), levels = names(FORUM_COLS))) |>
    pivot_longer(any_of(names(lab)), names_to = "measure") |> filter(!is.na(value)) |>
    mutate(measure = factor(lab[measure], levels = lab))
  d$mon <- droplevels(d$mon)
  p <- ggplot(d, aes(mon, value, colour = forum, linetype = year, group = interaction(forum, year))) +
    geom_line(linewidth = 0.9) + geom_point(size = 1.8) +
    facet_wrap(~measure, scales = "free_y", ncol = 5, labeller = label_wrap_gen(28)) +
    scale_colour_manual(values = FORUM_COLS, name = NULL) + scale_linetype_manual(values = YEAR_LT, name = NULL) +
    labs(title = "The forums month by month: 2026 against the same months of 2025",
         subtitle = "Network measures: users with 3+ posts and comments in the month, linked when they commented in 2+ of the same threads. Mainly / only here: over the 3 months up to each month",
         x = NULL, y = NULL, caption = cap(SOURCE)) +
    theme_memo(10) + theme(legend.position = "top", panel.spacing = unit(12, "pt"))
  save_fig(p, "Y2_monthly_measures", w = 15, h = 7, data = d |> select(forum, month, year, period, measure, value))
}

# ---- Y3 mixing by status
ms <- rd("mixing_status.csv")
if (!is.null(ms) && nrow(ms)) {
  short <- c("New this month" = "new", "Joined in the previous 3 months" = "recent", "Earlier" = "earlier")
  d <- ms |> mutate(pair = paste(short[status_a], "x", short[status_b]), year = substr(month, 1, 4),
                    mon = factor(MONTHS[as.integer(substr(month, 6, 7))], levels = MONTHS),
                    forum = factor(paste0("r/", forum), levels = names(FORUM_COLS)))
  d$mon <- droplevels(d$mon)
  p <- ggplot(d, aes(mon, ratio, colour = pair, linetype = year, group = interaction(pair, year))) +
    geom_hline(yintercept = 1, colour = "grey60") +
    geom_line(linewidth = 0.9) + geom_point(size = 1.8) + facet_wrap(~forum, nrow = 1) + scale_y_log10() +
    scale_linetype_manual(values = YEAR_LT, name = NULL) +
    labs(title = "Do newcomers end up in the same threads as established users?",
         subtitle = "Tie weight between users by status, observed / expected if people met regardless of status (1 = as expected; log scale)",
         x = NULL, y = "Observed / expected", colour = NULL, caption = cap(SOURCE)) +
    theme_memo(10) + theme(legend.position = "top")
  save_fig(p, "Y3_mixing_by_status", w = 12, h = 5, data = d |> select(-mon))
}

# ---- Y4 sociograms by month
for (f in FORUMS) {
  files <- sort(list.files(smp, pattern = sprintf("^%s_[0-9]{4}-[0-9]{2}_sample_edges\\.csv\\.gz$", f)))
  if (!length(files)) next
  pts <- list(); segs <- list(); notes <- c()
  for (fl in files) {
    m <- sub(sprintf("^%s_([0-9]{4}-[0-9]{2})_.*$", f), "\\1", fl)
    e <- read.csv(gzfile(file.path(smp, fl)), colClasses = c(user_a = "character", user_b = "character"))
    v <- read.csv(gzfile(file.path(smp, sub("_edges", "_nodes", fl))), colClasses = c(user = "character"))
    if (nrow(e) == 0) next
    g <- graph_from_data_frame(e, directed = FALSE, vertices = v)
    g <- delete_vertices(g, degree(g) == 0)
    set.seed(7847)
    lay <- layout_with_fr(g, weights = E(g)$weight_frac / max(E(g)$weight_frac))
    lay <- scale(lay)                                      # comparable panel extents
    mlab <- format(as.Date(paste0(m, "-01")), "%b")
    pts[[m]] <- data.frame(month = mlab, year = substr(m, 1, 4), user = V(g)$name,
                           forum_share = if (is.null(V(g)$forum_share)) NA_real_ else V(g)$forum_share, x = lay[, 1], y = lay[, 2], items = pmax(1, V(g)$items),
                           status = V(g)$status, home_raw = V(g)$home, ai_sub = V(g)$ai_sub)
    el <- igraph::as_data_frame(g, what = "edges")
    el <- el[el$weight_frac >= quantile(el$weight_frac, 0.8), ]
    xy <- pts[[m]]
    segs[[m]] <- data.frame(month = mlab, year = substr(m, 1, 4), x = xy$x[match(el$from, xy$user)], y = xy$y[match(el$from, xy$user)],
                            xend = xy$x[match(el$to, xy$user)], yend = xy$y[match(el$to, xy$user)])
    notes[m] <- sprintf("%s %s: %.0f%% new", mlab, substr(m, 1, 4), 100 * mean(V(g)$status == "New this month"))
  }
  if (!length(pts)) next
  P <- bind_rows(pts); S <- bind_rows(segs)
  lv <- intersect(MONTHS, unique(P$month)); P$month <- factor(P$month, levels = lv); S$month <- factor(S$month, levels = lv)
  P$share_band <- share_band(P$forum_share)
  hd <- home_display(P$home_raw, ifelse(is.na(P$ai_sub), "", P$ai_sub), f)   # the same AI subreddits named in every month
  P$home <- hd$label
  home_cols <- c(hd$cols, setNames("#F0F0F0", grep("^Not active", unique(P$home), value = TRUE)))
  for (v in list(list(col = "status", cols = STATUS_COLS, name = NULL, file = "Y4_sociogram_status", what = "who is new"),
                 list(col = "home", cols = home_cols, name = sprintf("Most active outside r/%s", f), file = "Y4b_sociogram_home",
                      what = "home communities"),
                 list(col = "share_band", cols = SHARE_COLS, name = sprintf("Activity in r/%s (3 months)", f),
                      file = "Y4c_sociogram_share", what = "is this their main community?"))) {
    P2 <- P[order(P[[v$col]] == "New this month"), ]
    p <- ggplot() +
      geom_segment(data = S, aes(x, y, xend = xend, yend = yend), colour = "grey55", alpha = 0.12, linewidth = 0.2) +
      geom_point(data = P2, aes(x, y, fill = .data[[v$col]], size = items), shape = 21, colour = "white", stroke = 0.25) +
      facet_grid(year ~ month, switch = "y") +
      scale_fill_manual(values = v$cols, name = v$name, drop = TRUE, na.value = "#CCCCCC") +
      scale_size(trans = "log10", range = c(0.7, 5), name = "Posts and comments\nthat month") +
      guides(fill = guide_legend(override.aes = list(size = 4), order = 1),
             size = guide_legend(override.aes = list(fill = "grey60"), order = 2)) +
      labs(title = sprintf("r/%s thread co-participation by month: %s", f, v$what),
           subtitle = wrap_format(230)(paste("Each month: the 150 active users (3+ posts and comments) with most ties and a random sample of the rest.",
                            "2025 above, 2026 below.", paste(notes, collapse = "; "))),
           caption = cap(paste("Each point is one pseudonymous user; no users are identified. Ties: comments in the same threads",
                               "(fractional weights); strongest 20% drawn.", SOURCE))) +
      theme_void() + theme(legend.position = "bottom", strip.text = element_text(face = "bold"),
                           strip.text.y.left = element_text(angle = 90, face = "bold"),
                           plot.title = element_text(face = "bold"), plot.subtitle = element_text(colour = "grey30", size = 9),
                           plot.caption = element_text(colour = "grey45", hjust = 0, size = 8))
    ggsave(file.path(out, sprintf("%s_%s.png", v$file, f)), p, width = 4 * length(lv) + 1.5,
           height = 4.2 * length(unique(P$year)) + 2, dpi = 200, bg = "white")
    cat("   ", v$file, "_", f, "\n", sep = "")
  }
}
# ---- Y5 home composition by month, 2025 vs 2026
cp <- rd("composition.csv")
if (!is.null(cp) && nrow(cp)) {
  d <- cp |> group_by(forum, month, home) |> summarise(share = sum(share_of_users), .groups = "drop") |>
    mutate(year = substr(month, 1, 4), mon = factor(MONTHS[as.integer(substr(month, 6, 7))], levels = MONTHS),
           forum = factor(paste0("r/", forum), levels = names(FORUM_COLS)))
  d$mon <- droplevels(d$mon)
  cols <- c("AI communities" = "#882255", HOME_BASE_COLS, "Unknown (02's user tables end earlier)" = "#F0F0F0")
  cols <- cols[!names(cols) %in% c("Politics: left", "Politics: right", "Politics: general")]
  d$home <- factor(d$home, levels = names(cols))
  p <- ggplot(d, aes(mon, share, fill = home)) + geom_col(width = 0.8) + facet_grid(year ~ forum) +
    scale_y_continuous(labels = percent, expand = c(0, 0)) + scale_fill_manual(values = cols, name = NULL, drop = TRUE) +
    labs(title = "Where commenters are most active outside the forum, 2025 vs 2026",
         subtitle = "Share of each month's posters and commenters by home community (most active outside the forum over the 3 months up to that month)",
         x = NULL, y = "Share of users", caption = cap(SOURCE)) +
    theme_memo(10) + theme(legend.position = "right")
  save_fig(p, "Y5_home_composition", w = 12, h = 6.5, data = d |> select(-mon))
}
cat("Done:", out, "\n")
