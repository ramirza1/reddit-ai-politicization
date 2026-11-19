# 07_figures.R: storyline figures for the memo (F1-F7), from the shared count tables.
#
#   Rscript scripts/07_figures.R                      # from the repo folder
#   Rscript scripts/07_figures.R --config config/paths.yaml
#
# Reads (no text, no user IDs; all in <outputs_root>, default <repo>/outputs):
#   ai_filter/latest/monthly_counts.csv      from 01_ai_filter.py
#   issue_counts/latest/issue_monthly.csv    from 06_issue_counts.py
# Writes one folder per run, never overwritten, plus a copy in latest/:
#   <outputs_root>/figures/runs/<YYYYMMDD_HHMMSS>/  F1 ... F7 as PNG (300 dpi) and PDF, the data behind
#   each figure as CSV (so every number in the memo can be traced), and run_info.txt.
#
# Packages: ggplot2, dplyr, tidyr, readr, scales, yaml, ggrepel
#   install.packages(c("ggplot2", "dplyr", "tidyr", "readr", "scales", "yaml", "ggrepel"))
#
# Figures (from the 18 Nov analysis memo, adapted):
#   F1  the dataset: one bubble per subreddit, sized by active users (Aug 2026), grouped by category
#   F2  monthly comments by community type (AI communities vs politics vs local vs AskReddit)
#   F3  AI share of posts and of comments, by category (AI and tech subreddits left out)
#   F4  AI raised in non-AI threads, by category
#   F5  data centres: (a) by category over time, (b) local subreddits before vs 2026, (c) political
#       subreddits in 2026
#   F6  r/antiai against r/ChatGPT and other AI communities: (a) active users per month, (b) members
#       vs weekly visitors vs active users (snapshot)
#   F7  issues within AI talk, before ChatGPT vs 2026, by category

suppressPackageStartupMessages({
  library(ggplot2); library(dplyr); library(tidyr); library(readr); library(scales); library(yaml)
})
has_repel <- requireNamespace("ggrepel", quietly = TRUE)

# --------------------------------------------------------------------------- settings

START <- "2021-11"; END <- "2026-10"
BEFORE <- c("2021-11", "2022-11")          # the year before ChatGPT
NOW <- c("2026-01", "2026-10")
CHATGPT <- as.Date("2022-11-30"); ELECTION <- as.Date("2024-11-05")
MIN_USERS <- 250                           # subreddit-level figures: median active users a month in 2026
SOURCE <- "Source: Reddit (Arctic Shift archive), 62 subreddits, Nov 2021 to Oct 2026; AI keyword filter."

# Snapshot of Reddit's own community stats (from the analysis memo, 18 Nov 2026, 4:45pm ET).
# Edit or extend when the subscriber counts script has run.
SNAPSHOT <- tribble(
  ~subreddit, ~measure, ~value,
  "antiai",  "Members (joined)",     426419,
  "antiai",  "Weekly visitors",      2300000,
  "ChatGPT", "Members (joined)",     11700000,
  "ChatGPT", "Weekly visitors",      2300000
)
SNAPSHOT_NOTE <- "Members and weekly visitors: Reddit community pages, 18 Nov 2026. Active users: posted or commented in Oct 2026 (archive)."

# Colours: AI and tech in reds, politics in blues (grouped visually), then the rest.
CAT_COLS <- c(
  "AI communities"        = "#882255",
  "Tech"                  = "#CC6677",
  "Work and creative"     = "#DDAA33",
  "Politics: ideological" = "#117733",
  "Cross-partisan Q&A"    = "#88CCEE",
  "Politics: general"     = "#1F4E79",
  "Politics: partisan"    = "#4477AA",
  "Local"                 = "#E07B39",
  "General (comparator)"  = "#444444"
)
CAT_LABELS <- c("General (comparator)" = "AskReddit (comparator)")
cat_label <- function(x) ifelse(x %in% names(CAT_LABELS), CAT_LABELS[x], x)

theme_memo <- function(base = 11) {
  theme_minimal(base_size = base) +
    theme(plot.title = element_text(face = "bold", size = base + 2),
          plot.subtitle = element_text(colour = "grey30"),
          plot.caption = element_text(colour = "grey45", size = base - 3, hjust = 0),
          plot.title.position = "plot", plot.caption.position = "plot",
          panel.grid.minor = element_blank(), legend.position = "right",
          strip.text = element_text(face = "bold", hjust = 0))
}

# --------------------------------------------------------------------------- paths and data

args <- commandArgs(trailingOnly = TRUE)
script_dir <- tryCatch(dirname(normalizePath(sub("--file=", "", grep("--file=", commandArgs(FALSE), value = TRUE)))),
                       error = function(e) getwd())
repo <- normalizePath(file.path(script_dir, ".."))
cfg_path <- if ("--config" %in% args) args[which(args == "--config") + 1] else file.path(repo, "config", "paths.yaml")
cfg <- if (file.exists(cfg_path)) yaml::read_yaml(cfg_path) else list()
outputs <- if (!is.null(cfg$outputs_root)) cfg$outputs_root else file.path(repo, "outputs")

mc_path <- file.path(outputs, "ai_filter", "latest", "monthly_counts.csv")
is_path <- file.path(outputs, "issue_counts", "latest", "issue_monthly.csv")
if (!file.exists(mc_path)) stop("Not found: ", mc_path, " (run 01_ai_filter.py, or set outputs_root)")

mc <- read_csv(mc_path, show_col_types = FALSE) |>
  rename_with(~ sub("^﻿", "", .x)) |>
  filter(month >= START, month <= END) |>
  mutate(date = as.Date(paste0(month, "-01")))

run_id <- format(Sys.time(), "%Y%m%d_%H%M%S")
out <- file.path(outputs, "figures", "runs", run_id)
dir.create(out, recursive = TRUE, showWarnings = FALSE)
made <- character()

save_fig <- function(p, name, w = 9, h = 5.5, data = NULL) {
  ggsave(file.path(out, paste0(name, ".png")), p, width = w, height = h, dpi = 300, bg = "white")
  ggsave(file.path(out, paste0(name, ".pdf")), p, width = w, height = h, bg = "white")
  if (!is.null(data)) write_csv(data, file.path(out, paste0(name, "_data.csv")))
  made <<- c(made, name)
  cat("  ", name, "\n")
}

roll3 <- function(x) {                    # 3-month trailing average (uses what is there at the start)
  m <- cbind(x, dplyr::lag(x), dplyr::lag(x, 2))
  out <- rowMeans(m, na.rm = TRUE)
  out[is.nan(out)] <- NA
  out
}

events <- function(ymax_label = TRUE) {
  list(geom_vline(xintercept = c(CHATGPT, ELECTION), linetype = "dashed", colour = "grey55", linewidth = 0.4),
       annotate("text", x = CHATGPT, y = Inf, label = " ChatGPT released", hjust = 0, vjust = 1.5, size = 3, colour = "grey35"),
       annotate("text", x = ELECTION, y = Inf, label = " 2024 election", hjust = 0, vjust = 1.5, size = 3, colour = "grey35"))
}

short_lab <- function(x) {          # 1.2M, 65k (scales' cut_short_scale fails on some values in older versions)
  ifelse(is.na(x), NA, ifelse(abs(x) >= 1e6, paste0(format(round(x / 1e6, 1), trim = TRUE, drop0trailing = TRUE), "M"),
         ifelse(abs(x) >= 1e3, paste0(round(x / 1e3), "k"), vapply(x, \(v) format(v, scientific = FALSE, trim = TRUE), ""))))
}
end_labels <- function(ends, col, bold = TRUE) {   # line labels at the right end, kept apart
  if (has_repel) {
    ggrepel::geom_text_repel(data = ends, aes(label = .data[[col]]), hjust = 0, direction = "y", nudge_x = 30,
                             size = 3.3, fontface = if (bold) "bold" else "plain", segment.colour = NA,
                             min.segment.length = Inf, box.padding = 0.15, show.legend = FALSE)
  } else {
    geom_text(data = ends, aes(label = paste0(" ", .data[[col]])), hjust = 0, size = 3.3,
              fontface = if (bold) "bold" else "plain", show.legend = FALSE)
  }
}
pct_lab <- function(x) paste0(format(x, trim = TRUE, drop0trailing = TRUE, scientific = FALSE), "%")

# Totals by category and month, with the shares used below
by_cat <- mc |>
  group_by(category, month, date) |>
  summarise(across(c(submissions, comments, ai_submissions, ai_comments, ai_comments_outside_ai_threads,
                     data_centre_submissions, data_centre_comments, authors, ai_authors), \(x) sum(x, na.rm = TRUE)),
            .groups = "drop") |>
  mutate(ai_post_pct = 100 * ai_submissions / submissions,
         ai_com_pct = 100 * ai_comments / comments,
         outside_pct = 100 * ai_comments_outside_ai_threads / comments,
         dc_per_100k = 1e5 * (data_centre_comments + data_centre_submissions) / (comments + submissions))

# Subreddit size: median active users a month in 2026
size_2026 <- mc |> filter(month >= NOW[1], month <= NOW[2]) |>
  group_by(subreddit, category) |> summarise(users_2026 = median(authors), .groups = "drop")

cat("Figures ->", out, "\n")

# --------------------------------------------------------------------------- F1 the dataset

pack <- function(r) {
  # Greedy circle packing: largest first, each placed at the first free point on a spiral.
  o <- order(r, decreasing = TRUE); r <- r[o]
  x <- y <- numeric(length(r))
  for (i in seq_along(r)) {
    if (i == 1) next
    placed <- FALSE; a <- 0; step <- 0
    while (!placed) {
      d <- 0.35 * sqrt(step) * max(r) ; px <- d * cos(a); py <- d * sin(a)
      if (all(sqrt((px - x[1:(i - 1)])^2 + (py - y[1:(i - 1)])^2) >= r[1:(i - 1)] + r[i] + 0.02 * max(r))) {
        x[i] <- px; y[i] <- py; placed <- TRUE
      }
      a <- a + 0.35; step <- step + 1
    }
  }
  res <- data.frame(x = x, y = y, r = r)
  res[order(o), ]
}

f1 <- mc |> filter(month == "2026-08") |> select(subreddit, category, users = authors) |>
  filter(users > 0) |>
  mutate(r = sqrt(users))
f1 <- f1 |> group_by(category) |> group_modify(\(d, k) bind_cols(d, pack(d$r)[, c("x", "y")])) |> ungroup()
circle_pts <- f1 |> rowwise() |>
  reframe(subreddit = subreddit, category = category,
          t = seq(0, 2 * pi, length.out = 60), cx = x + r * cos(t), cy = y + r * sin(t))
f1 <- f1 |> mutate(cat_lab = factor(cat_label(category), levels = cat_label(names(CAT_COLS))),
                   label_size = 2.6)
# Label a bubble only if its name fits inside: panels share one scale, about 3 inches wide each.
units_per_inch <- (max(f1$x + f1$r) - min(f1$x - f1$r)) / 3
char_in <- 0.6 * 2.6 * 2.845 / 72                  # approximate width of one character at size 2.6, inches
f1 <- f1 |> mutate(label = ifelse(1.6 * r >= nchar(paste0("r/", subreddit)) * char_in * units_per_inch,
                                  paste0("r/", subreddit), ""))
circle_pts <- circle_pts |> mutate(cat_lab = factor(cat_label(category), levels = cat_label(names(CAT_COLS))))
cat_totals <- f1 |> group_by(cat_lab) |> summarise(n = n(), users = sum(users), .groups = "drop") |>
  mutate(strip = paste0(cat_lab, "\n", n, ifelse(n == 1, " subreddit, ", " subreddits, "), comma(users, accuracy = 1), " active users"))
strip_lab <- setNames(cat_totals$strip, cat_totals$cat_lab)
p <- ggplot() +
  geom_polygon(data = circle_pts, aes(cx, cy, group = subreddit, fill = category), colour = "white", alpha = 0.9) +
  geom_text(data = f1, aes(x, y, label = label, size = label_size), colour = "white", fontface = "bold") +
  scale_size_identity() +
  facet_wrap(~cat_lab, nrow = 3, labeller = as_labeller(strip_lab)) +
  scale_fill_manual(values = CAT_COLS, guide = "none") +
  coord_equal() + theme_void(base_size = 10) +
  theme(strip.text = element_text(face = "bold", size = 8.5, hjust = 0.5, margin = margin(4, 0, 4, 0)),
        plot.title = element_text(face = "bold", size = 13), plot.subtitle = element_text(colour = "grey30"),
        plot.caption = element_text(colour = "grey45", size = 7.5, hjust = 0), plot.margin = margin(10, 10, 10, 10)) +
  labs(title = "The dataset: 62 subreddits in nine groups",
       subtitle = "Bubble area = active users (posted or commented) in August 2026",
       caption = paste(SOURCE, "Bubble areas are comparable across panels."))
save_fig(p, "F1_dataset_bubbles", w = 10, h = 8.5, data = f1 |> select(category, subreddit, users_aug_2026 = users))

# --------------------------------------------------------------------------- F2 activity

grp <- function(cat) case_when(
  cat == "AI communities" ~ "AI communities",
  cat %in% c("Politics: general", "Politics: partisan", "Politics: ideological", "Cross-partisan Q&A") ~ "Politics",
  cat == "Local" ~ "Local (state and city)",
  cat == "General (comparator)" ~ "AskReddit",
  TRUE ~ NA_character_)
f2 <- by_cat |> mutate(group = grp(category)) |> filter(!is.na(group)) |>
  group_by(group, date) |> summarise(comments = sum(comments), .groups = "drop") |>
  arrange(group, date) |> group_by(group) |> mutate(comments_3m = roll3(comments)) |> ungroup()
f2_cols <- c("AI communities" = CAT_COLS[["AI communities"]], "Politics" = CAT_COLS[["Politics: general"]],
             "Local (state and city)" = CAT_COLS[["Local"]], "AskReddit" = CAT_COLS[["General (comparator)"]])
ends <- f2 |> group_by(group) |> slice_max(date, n = 1)
p <- ggplot(f2, aes(date, comments_3m, colour = group)) +
  events() +
  geom_line(aes(linetype = group == "AskReddit"), linewidth = 1) +
  scale_linetype_manual(values = c(`FALSE` = "solid", `TRUE` = "22"), guide = "none") +
  scale_colour_manual(values = f2_cols, guide = "none") +
  end_labels(ends, "group") +
  scale_y_log10(labels = short_lab, breaks = c(1e4, 3e4, 1e5, 3e5, 1e6, 3e6, 1e7, 3e7)) +
  scale_x_date(breaks = as.Date(paste0(2022:2026, "-01-01")), date_labels = "%Y",
               limits = as.Date(c("2021-11-01", "2027-11-01")), expand = expansion(mult = c(0.01, 0))) +
  labs(title = "AI communities grew steadily from 2023; politics peaked with the 2024 election",
       subtitle = "Comments per month, 3-month average (log scale). Politics = general, partisan, ideological and cross-partisan subreddits.", x = NULL, y = NULL, caption = SOURCE) +
  theme_memo()
save_fig(p, "F2_activity_by_type", data = f2)

# --------------------------------------------------------------------------- F3 and F4 AI share

non_ai <- setdiff(names(CAT_COLS), c("AI communities", "Tech"))
share_lines <- function(d, value, title, subtitle, name, facet = NULL) {
  d <- d |> filter(category %in% non_ai) |> arrange(category, date) |>
    group_by(category, across(any_of("measure"))) |> mutate(v = roll3(.data[[value]])) |> ungroup() |>
    filter(!is.na(v), v > 0) |>
    mutate(cat_lab = factor(cat_label(category), levels = cat_label(names(CAT_COLS))))
  last <- d |> group_by(cat_lab, across(any_of("measure"))) |> slice_max(date, n = 1)
  p <- ggplot(d, aes(date, v, colour = category)) +
    events() +
    geom_line(aes(linetype = category == "General (comparator)"), linewidth = 0.9) +
    scale_linetype_manual(values = c(`FALSE` = "solid", `TRUE` = "22"), guide = "none") +
    scale_colour_manual(values = CAT_COLS, breaks = names(CAT_COLS), labels = cat_label, name = NULL) +
    scale_y_log10(labels = pct_lab, breaks = c(0.01, 0.03, 0.1, 0.3, 1, 3, 10)) +
    scale_x_date(date_breaks = "1 year", date_labels = "%Y") +
    labs(title = title, subtitle = subtitle, x = NULL, y = NULL, caption = SOURCE) +
    theme_memo()
  if (!is.null(facet)) p <- p + facet_wrap(as.formula(paste("~", facet)))
  p
}

f3 <- by_cat |> select(category, date, month, `AI-matched posts (% of posts)` = ai_post_pct,
                       `AI-matched comments (% of comments)` = ai_com_pct) |>
  pivot_longer(starts_with("AI-matched"), names_to = "measure", values_to = "pct")
p <- share_lines(f3, "pct", "AI has long been part of work and creative talk, and is rising in politics",
                 "Share mentioning AI, 3-month average (log scale). AI communities and tech subreddits not shown.",
                 "F3", facet = "measure")
save_fig(p, "F3_ai_share_by_category", w = 11, h = 5.5, data = f3)

p <- share_lines(by_cat, "outside_pct", "AI increasingly comes up inside other conversations",
                 "AI-matched comments in threads whose post is not about AI, % of all comments, 3-month average (log scale)",
                 "F4")
save_fig(p, "F4_ai_in_non_ai_threads", data = by_cat |> select(category, month, outside_pct))

# --------------------------------------------------------------------------- F5 data centres

dc_cats <- c("Local", "Cross-partisan Q&A", "Politics: general", "Politics: partisan", "Politics: ideological", "General (comparator)")
f5a <- by_cat |> filter(category %in% dc_cats) |> arrange(category, date) |>
  group_by(category) |> mutate(dc_3m = roll3(dc_per_100k)) |> ungroup()
p <- ggplot(f5a, aes(date, dc_3m, colour = category)) +
  events() +
  geom_line(aes(linetype = category == "General (comparator)"), linewidth = 0.9) +
  scale_linetype_manual(values = c(`FALSE` = "solid", `TRUE` = "22"), guide = "none") +
  scale_colour_manual(values = CAT_COLS, breaks = names(CAT_COLS), labels = cat_label, name = NULL) +
  scale_x_date(date_breaks = "1 year", date_labels = "%Y") +
  scale_y_continuous(labels = comma) +
  labs(title = "Data centres took off in local subreddits from mid-2025, then in political ones",
       subtitle = "Posts and comments mentioning data centres, per 100,000 posts and comments, 3-month average",
       x = NULL, y = NULL, caption = SOURCE) +
  theme_memo()
save_fig(p, "F5a_data_centres_by_category", data = f5a |> select(category, month, dc_per_100k, dc_3m))

per_sub <- mc |>
  mutate(period = case_when(month >= BEFORE[1] & month <= BEFORE[2] ~ "Before ChatGPT (Nov 2021-Nov 2022)",
                            month >= NOW[1] & month <= NOW[2] ~ "2026 (Jan-Oct)")) |>
  filter(!is.na(period)) |>
  group_by(subreddit, category, period) |>
  summarise(dc = sum(data_centre_comments + data_centre_submissions), items = sum(comments + submissions), .groups = "drop") |>
  mutate(per_100k = 1e5 * dc / items) |>
  left_join(size_2026, by = c("subreddit", "category"))

f5b <- per_sub |> filter(category == "Local") |>
  mutate(subreddit = paste0("r/", subreddit),
         period = factor(period, levels = c("Before ChatGPT (Nov 2021-Nov 2022)", "2026 (Jan-Oct)")))
ord <- f5b |> filter(period == "2026 (Jan-Oct)") |> arrange(per_100k) |> pull(subreddit)
f5b <- f5b |> mutate(subreddit = factor(subreddit, levels = ord))
p <- ggplot(f5b, aes(per_100k, subreddit)) +
  geom_line(aes(group = subreddit), colour = "grey75", linewidth = 1.2) +
  geom_point(aes(colour = period), size = 2.8) +
  scale_colour_manual(values = c("Before ChatGPT (Nov 2021-Nov 2022)" = "grey60", "2026 (Jan-Oct)" = CAT_COLS[["Local"]]), name = NULL) +
  scale_x_continuous(labels = comma) +
  labs(title = "Every local subreddit discusses data centres far more in 2026",
       subtitle = "Mentions per 100,000 posts and comments. r/nova (Northern Virginia) already stood out before ChatGPT.",
       x = NULL, y = NULL, caption = SOURCE) +
  theme_memo() + theme(legend.position = "top", legend.justification = "left")
save_fig(p, "F5b_data_centres_local", w = 8.5, h = 5.5, data = f5b)

pol_cats <- c("Politics: general", "Politics: partisan", "Politics: ideological", "Cross-partisan Q&A")
f5c <- per_sub |> filter(category %in% pol_cats, period == "2026 (Jan-Oct)", users_2026 >= MIN_USERS) |>
  mutate(subreddit = reorder(paste0("r/", subreddit), per_100k))
p <- ggplot(f5c, aes(per_100k, subreddit, fill = category)) +
  geom_col(width = 0.7) +
  scale_fill_manual(values = CAT_COLS, breaks = names(CAT_COLS), labels = cat_label, name = NULL) +
  scale_x_continuous(labels = comma, expand = expansion(mult = c(0, 0.05))) +
  labs(title = "Among political subreddits, cross-partisan and moderate forums lead on data centres",
       subtitle = paste0("Mentions per 100,000 posts and comments, Jan-Oct 2026. Subreddits with at least ", MIN_USERS,
                         " active users a month."),
       x = NULL, y = NULL, caption = SOURCE) +
  theme_memo() + theme(legend.position = "top", legend.justification = "left")
save_fig(p, "F5c_data_centres_political", w = 8.5, h = 5.5, data = f5c)

# --------------------------------------------------------------------------- F6 r/antiai

ai_focus <- c("antiai", "ChatGPT", "ClaudeAI", "singularity", "aiwars")
f6 <- mc |> filter(subreddit %in% ai_focus, month >= "2023-01") |>
  select(subreddit, month, date, authors) |>
  mutate(highlight = subreddit %in% c("antiai", "ChatGPT"))
f6_cols <- c(antiai = "#882255", ChatGPT = "#1F4E79", ClaudeAI = "grey60", singularity = "grey72", aiwars = "grey50")
ends <- f6 |> group_by(subreddit) |> slice_max(date, n = 1)
p <- ggplot(f6, aes(date, authors, colour = subreddit)) +
  geom_line(aes(linewidth = highlight)) +
  scale_linewidth_manual(values = c(`TRUE` = 1.3, `FALSE` = 0.6), guide = "none") +
  scale_colour_manual(values = f6_cols, guide = "none") +
  end_labels(ends |> mutate(lab = paste0("r/", subreddit)), "lab", bold = FALSE) +
  scale_y_continuous(labels = short_lab) +
  scale_x_date(breaks = as.Date(c("2023-01-01", "2024-01-01", "2025-01-01", "2026-01-01")), date_labels = "%Y",
               limits = as.Date(c("2023-01-01", "2027-03-01")), expand = expansion(mult = c(0.01, 0))) +
  labs(title = "r/antiai went from almost nothing in spring 2025 to the most active AI subreddit",
       subtitle = "Active users per month (posted or commented at least once)", x = NULL, y = NULL, caption = SOURCE) +
  theme_memo()
save_fig(p, "F6a_antiai_active_users", data = f6)

active_oct <- mc |> filter(subreddit %in% unique(SNAPSHOT$subreddit), month == "2026-10") |>
  transmute(subreddit, measure = "Active users (Oct 2026)", value = authors)
f6b <- bind_rows(SNAPSHOT, active_oct) |>
  mutate(measure = factor(measure, levels = c("Members (joined)", "Weekly visitors", "Active users (Oct 2026)")),
         subreddit = paste0("r/", subreddit))
p <- ggplot(f6b, aes(measure, value, colour = subreddit)) +
  geom_line(aes(group = subreddit), linewidth = 0.8, alpha = 0.5) +
  geom_point(size = 4) +
  geom_text(aes(label = short_lab(value)), nudge_x = 0.12, hjust = 0, size = 3.4, show.legend = FALSE) +
  scale_colour_manual(values = c("r/antiai" = "#882255", "r/ChatGPT" = "#1F4E79"), name = NULL) +
  scale_y_log10(labels = short_lab, breaks = c(1e4, 3e4, 1e5, 3e5, 1e6, 3e6, 1e7, 3e7)) +
  labs(title = "r/antiai: 1/27th of r/ChatGPT's members, the same weekly visitors, more active users",
       subtitle = "Visitors who are not members suggest traffic from feeds and recommendations (log scale)",
       x = NULL, y = NULL, caption = SNAPSHOT_NOTE) +
  theme_memo() + theme(legend.position = "top", legend.justification = "left")
save_fig(p, "F6b_antiai_members_vs_activity", w = 8, h = 5, data = f6b)

# --------------------------------------------------------------------------- F7 issues

if (file.exists(is_path)) {
  iss <- read_csv(is_path, show_col_types = FALSE) |> rename_with(~ sub("^﻿", "", .x)) |>
    mutate(period = case_when(month >= BEFORE[1] & month <= BEFORE[2] ~ "Before ChatGPT",
                              month >= NOW[1] & month <= NOW[2] ~ "2026")) |>
    filter(!is.na(period)) |>
    group_by(category, period, issue) |> summarise(n = sum(posts + comments), .groups = "drop")
  tot <- iss |> filter(issue == "(all AI matches)") |> select(category, period, total = n)
  f7_cats <- c("Politics: general", "Politics: partisan", "Cross-partisan Q&A", "Local", "Work and creative", "General (comparator)")
  f7 <- iss |> filter(issue != "(all AI matches)", category %in% f7_cats) |>
    left_join(tot, by = c("category", "period")) |>
    mutate(share = 100 * n / total, issue = ifelse(issue == "(no issue)", "No issue mentioned", issue)) |>
    select(category, period, issue, share, n, total) |>
    complete(category, period, issue, fill = list(share = 0, n = 0))
  ord <- f7 |> filter(period == "2026", issue != "No issue mentioned") |> group_by(issue) |>
    summarise(s = mean(share)) |> arrange(s) |> pull(issue)
  f7 <- f7 |> mutate(issue = factor(issue, levels = c("No issue mentioned", ord)),
                     period = factor(period, levels = c("Before ChatGPT", "2026")),
                     cat_lab = factor(cat_label(category), levels = cat_label(f7_cats)))
  ns <- f7 |> distinct(cat_lab, period, total) |> filter(!is.na(total)) |>
    group_by(cat_lab) |> summarise(lab = paste0(cat_lab[1], "\n(AI matches: ", comma(total[period == "Before ChatGPT"]),
                                                 " before, ", comma(total[period == "2026"]), " in 2026)"))
  p <- ggplot(f7, aes(share, issue)) +
    geom_line(aes(group = issue), colour = "grey75", linewidth = 0.9) +
    geom_point(aes(colour = period, shape = period), size = 2) +
    scale_colour_manual(values = c("Before ChatGPT" = "grey55", "2026" = "#1F4E79"), name = NULL) +
    scale_shape_manual(values = c("Before ChatGPT" = 1, "2026" = 16), name = NULL) +
    facet_wrap(~cat_lab, ncol = 3, labeller = as_labeller(setNames(ns$lab, ns$cat_lab))) +
    scale_x_continuous(labels = \(x) paste0(x, "%")) +
    labs(title = "What AI talk is about: each kind of space has its own rising issue, and tool use rises everywhere",
         subtitle = "Share of AI-matched posts and comments mentioning each issue (one text can mention several)",
         x = NULL, y = NULL,
         caption = paste(SOURCE, "Issues from word lists (issue list v2.1): read levels as rough, directions as the finding.")) +
    theme_memo(10) + theme(legend.position = "top", legend.justification = "left", strip.text = element_text(size = 8.5))
  save_fig(p, "F7_issues_by_category", w = 12, h = 8.5, data = f7)
} else {
  cat("  F7 skipped: ", is_path, " not found (run 06_issue_counts.py)\n")
}

# --------------------------------------------------------------------------- records

writeLines(c(paste("run:", basename(out)), paste("time:", format(Sys.time())),
             paste("monthly_counts:", mc_path, "modified", format(file.info(mc_path)$mtime)),
             paste("issue_monthly:", is_path, if (file.exists(is_path)) paste("modified", format(file.info(is_path)$mtime)) else "missing"),
             paste("R:", R.version.string), paste("figures:", paste(made, collapse = ", "))),
           file.path(out, "run_info.txt"))
latest <- file.path(outputs, "figures", "latest")
unlink(latest, recursive = TRUE)
dir.create(latest, recursive = TRUE)
invisible(file.copy(list.files(out, full.names = TRUE), latest))
cat("Done:", length(made), "figures in", out, "(copied to figures/latest)\n")
