# 07_figures.R: figures for the memo, from the shared count tables.
#
#   Rscript scripts/07_figures.R                      # from the repo folder
#   Rscript scripts/07_figures.R --config config/paths.yaml
#   or in R / RStudio / VS Code:  source("scripts/07_figures.R")  with the repo folder as working directory
#
# Reads (no text, no user IDs; all in <outputs_root>, default <repo>/outputs):
#   ai_filter/latest/monthly_counts.csv      from 01_ai_filter.py (monthly_counts_adjusted.csv from
#                                            01b_bot_texts.py instead, when it exists)
#   issue_counts/latest/issue_monthly.csv    from 06_issue_counts.py
# Writes one folder per run, never overwritten, plus a copy in latest/:
#   <outputs_root>/figures/runs/<YYYYMMDD_HHMMSS>/   every figure as PNG (300 dpi) and PDF, the data behind
#   it as CSV, and run_info.txt.
#
# Packages: install.packages(c("ggplot2", "dplyr", "tidyr", "readr", "scales", "yaml"))
#
# Figures. Titles describe what is shown; the commentary belongs in the memo or on the slide.
#   F1   subreddits in the dataset as treemaps, area = posts and comments Jan-Oct 2026: F1 without r/AskReddit (its
#        share in the subtitle), F1b with it; F1c, F1d the same for AI discussion (all posts and comments in AI
#        communities, AI-matched ones elsewhere); F1e, F1f AI-matched posts and comments outside the AI communities
#   F2   monthly comments by community type (F2b: every type, with tech, work and creative, environment)
#   F3   share of posts (F3a) and comments (F3b) mentioning AI, by community type; F3 = both side by side
#   F4   share of comments mentioning AI in threads whose post is not about AI
#   F5   data center mentions: (a) by community type (a2: with environment); (b, c) state subreddits (50 states
#        and DC) over time and Jan-Oct 2026 (b2: with the average across states; c2: top 10 and the average);
#        (b3, c3) local subreddits (cities, r/nova, r/TexasPolitics), c3 with the average across states;
#        (d, e) political subreddits over time and Jan-Oct 2026. In the line charts, the 8 subreddits highest in
#        2026 are in color and the rest in grey.
#   F6   (a) active users in selected AI subreddits; (b) r/antiai and r/ChatGPT: members, weekly visitors,
#        active users as one panel, and (c, d, e) as separate charts
#   F7   issues mentioned in AI discussions, by period (issue list v3, labels in ISSUES below; the 10 most mentioned
#        issues in color): six panels together (F7; F7b with environment in place of r/AskReddit), four on one row
#        (F7c: all political subreddits combined, work and creative, environment, state and local) and each on its
#        own (F7_issues_<group>, including F7_issues_politics); F7d every issue by community type, Jan-Oct 2026
#   F8   issue content in AI discussions, Jan-Oct 2026: (a) share naming at least one issue vs no clear issue
#        content, by community type
#   F7 also comes without AI companies and models (file names ending _excl_ai_companies).
#   The v2.1 version of this script (15 issues) is in deprecated_scripts/.
#   F9   bot accounts and templates (filter version 2): (a) share of comments by bot accounts, by subreddit;
#        (b) AI-matched template texts removed, by subreddit
#   r/mentalhealth is left out of every figure (EXCLUDE_FROM_FIGURES).

suppressPackageStartupMessages({
  library(ggplot2); library(dplyr); library(tidyr); library(readr); library(scales); library(yaml)
})

# --------------------------------------------------------------------------- settings

START <- "2021-11"; END <- "2026-10"
# Kept in the study's data but left out of the figures (and the dashboard):
#   r/mentalhealth bans posts and comments about AI and chatbots, so its near-zero AI share
#   reflects moderation, not interest (rules checked 24 Nov 2026).
EXCLUDE_FROM_FIGURES <- c("mentalhealth")
BEFORE <- c("2021-11", "2022-11")          # the year before ChatGPT
NOW <- c("2026-01", "2026-10")
CHATGPT <- as.Date("2022-11-30"); ELECTION <- as.Date("2024-11-05")
MIN_USERS <- 250                           # subreddit-level figures: median active users a month in 2026
SOURCE <- "Source: Reddit (Arctic Shift archive), 62 subreddits, Nov 2021-Oct 2026; AI keyword filter."

# Reddit's own community stats (from the analysis memo, 18 Nov 2026, 4:45pm ET). Edit when updated.
SNAPSHOT <- tribble(
  ~subreddit, ~measure, ~value,
  "antiai",  "members",  426419,
  "antiai",  "visitors", 2300000,
  "ChatGPT", "members",  11700000,
  "ChatGPT", "visitors", 2300000
)
SNAPSHOT_SOURCE <- "Source: Reddit community pages, 18 Nov 2026."

# Colors: AI and tech in reds, politics in blues, then the rest; AskReddit dark gray and dashed.
CAT_COLS <- c(
  "AI communities"        = "#882255",
  "Tech"                  = "#CC6677",
  "Work and creative"     = "#DDAA33",
  "Environment"           = "#44AA99",
  "Mental health"         = "#AA4499",
  "Politics: ideological" = "#117733",
  "Cross-partisan Q&A"    = "#88CCEE",
  "Politics: general"     = "#1F4E79",
  "Politics: partisan"    = "#4477AA",
  "State and local"       = "#E07B39",
  "General (comparator)"  = "#444444"
)
cat_label <- function(x) ifelse(x == "General (comparator)", "AskReddit", x)

# Issues (config/issues.csv, list v3, 5 Dec 2026): a label for each issue id. Where an issue carries on from list v2.1
# it keeps its old name, so the figures read as before. An issue not listed here is shown by its id.
ISSUE_LIST <- "Issue list v3 (5 Dec 2026)"
ISSUES <- tribble(
  ~issue,                     ~label,
  "national_politics",        "Politicians and parties",
  "using_ai",                 "Using AI as a tool or source",
  "data_centers",             "Data centers, energy and water",
  "labor_automation",         "Jobs and work",
  "job_hunt",                 "Job hunting",
  "economy_capitalism",       "Economy and capitalism",
  "ai_images_slop",           "Slop and low-quality content",
  "military_security",        "Military and geopolitics",
  "law_regulation",           "Regulation and law",
  "ai_companies_models",      "AI companies and models",
  "ai_art_entertainment",     "AI art, video, music and games",
  "claude_coding",            "Coding with AI",
  "education",                "Education",
  "health_medicine",          "Health and medicine",
  "companion_chatbots",       "AI companions",
  "disability_accessibility", "Disability and accessibility",
  "bots_social_media",        "Bots and social media",
  "privacy_surveillance",     "Privacy and surveillance",
  "ai_capabilities",          "Capabilities and limits",
  "agi_existential_risk",     "AGI and existential risk",
  "ai_consciousness",         "AI consciousness",
  "pro_anti_debate",          "Pro- and anti-AI debate",
  "anti_ai_slurs",            "Anti-AI slurs"
)
issue_label <- function(id) ifelse(id %in% ISSUES$issue, ISSUES$label[match(id, ISSUES$issue)], gsub("_", " ", id))
# F7 comes in two versions: all issues, and without this broad one ("_excl_ai_companies"), which can crowd out the rest.
# It is taken out of the bars only: "no issue" above each bar is the same in both (texts naming none of the issues),
# since which texts name only this issue is not in the monthly counts.
BROAD_ISSUE <- "ai_companies_models"
TOP_N <- 10                                # F7: the 10 most mentioned issues get their own color, the rest are "Other issues"
POLITICS <- c("Politics: general", "Politics: partisan", "Politics: ideological", "Cross-partisan Q&A")

# Grouped community types for the overview charts (politics combined)
GROUP_COLS <- c("AI communities" = "#882255", "Tech" = "#CC6677", "Work and creative" = "#DDAA33", "Environment" = "#44AA99",
                "Politics" = "#1F4E79", "State and local" = "#E07B39", "AskReddit" = "#444444")
to_group <- function(cat) case_when(
  cat == "AI communities" ~ "AI communities", cat == "Tech" ~ "Tech", cat == "Work and creative" ~ "Work and creative",
  cat == "Environment" ~ "Environment",
  cat %in% POLITICS ~ "Politics", cat == "State and local" ~ "State and local", cat == "General (comparator)" ~ "AskReddit",
  TRUE ~ NA_character_)
POLITICS_NOTE <- "Politics = general, partisan, ideological and cross-partisan Q&A subreddits combined."

# Many-line palette (subreddit-level charts)
MANY <- c("#1F77B4", "#FF7F0E", "#2CA02C", "#D62728", "#9467BD", "#8C564B", "#E377C2", "#7F7F7F",
          "#BCBD22", "#17BECF", "#393B79", "#AD494A", "#637939", "#7B4173", "#E7BA52", "#3182BD")

us_spelling <- function(x) gsub("centre", "center", x)

# --------------------------------------------------------------------------- axes and theme

theme_memo <- function(base = 11) {
  theme_minimal(base_size = base) +
    theme(plot.title = element_text(face = "bold", size = base + 1.5),
          plot.subtitle = element_text(colour = "grey30"),
          plot.caption = element_text(colour = "grey45", size = base - 3, hjust = 0),
          plot.title.position = "plot", plot.caption.position = "plot",
          axis.line = element_line(colour = "black", linewidth = 0.4),
          axis.ticks = element_line(colour = "black", linewidth = 0.4),
          axis.ticks.length = unit(3, "pt"),
          axis.text = element_text(colour = "grey15"),
          panel.grid = element_blank(),
          legend.position = "right", legend.key.width = unit(18, "pt"),
          strip.text = element_text(face = "bold", hjust = 0),
          plot.margin = margin(6, 24, 6, 6))           # room on the right for the last x-axis label
}

# Monthly axis: Jan and Jul ticks, Nov 2021 to Oct 2026
x_months <- function(from = as.Date("2021-11-01"), to = as.Date("2026-10-01"),
                     breaks = seq(as.Date("2022-01-01"), as.Date("2026-07-01"), by = "6 months")) {
  scale_x_date(breaks = breaks, labels = function(d) format(d, "%b\n%Y"), limits = c(from, to),
               expand = expansion(mult = c(0.01, 0.01)))
}

# Linear y axis from 0, with labelled ticks at the bottom and the top
y_linear <- function(top, labels = comma, n = 5) {
  b <- pretty(c(0, top), n = n)
  scale_y_continuous(breaks = b, limits = range(b), labels = labels, expand = c(0, 0))
}

# Log y axis on a 1-3-10 grid, with labelled ticks at the bottom and the top
y_log <- function(lo, hi, labels) {
  grid <- sort(as.vector(outer(c(1, 3), 10^(-4:9))))
  a <- max(grid[grid <= lo]); b <- min(grid[grid >= hi])
  scale_y_log10(breaks = grid[grid >= a & grid <= b], limits = c(a, b), labels = labels, expand = c(0, 0))
}

short_lab <- function(x) {          # 1.2M, 65k
  vapply(x, function(v) {
    if (is.na(v)) return(NA_character_)
    if (abs(v) >= 1e6) return(paste0(format(round(v / 1e6, 1), trim = TRUE, drop0trailing = TRUE), "M"))
    if (abs(v) >= 1e3) return(paste0(format(round(v / 1e3, 1), trim = TRUE, drop0trailing = TRUE), "k"))
    format(v, scientific = FALSE, trim = TRUE)
  }, "")
}
pct_lab <- function(x) paste0(vapply(x, \(v) format(v, scientific = FALSE, trim = TRUE, drop0trailing = TRUE), ""), "%")

events <- function() {
  list(geom_vline(xintercept = c(CHATGPT, ELECTION), linetype = "dashed", colour = "grey55", linewidth = 0.4),
       annotate("text", x = CHATGPT, y = Inf, label = " ChatGPT released", hjust = 0, vjust = 1.5, size = 3, colour = "grey35"),
       annotate("text", x = ELECTION, y = Inf, label = " 2024 election", hjust = 0, vjust = 1.5, size = 3, colour = "grey35"))
}

roll3 <- function(x) {                    # 3-month trailing average (uses what is there at the start)
  m <- cbind(x, dplyr::lag(x), dplyr::lag(x, 2))
  out <- rowMeans(m, na.rm = TRUE)
  out[is.nan(out)] <- NA
  out
}

# --------------------------------------------------------------------------- paths and data

args <- commandArgs(trailingOnly = TRUE)
# Find the repo folder whether run with Rscript, sourced in R / RStudio / VS Code, or run line by line
find_repo <- function() {
  f <- sub("--file=", "", grep("--file=", commandArgs(FALSE), value = TRUE))           # Rscript
  if (!length(f)) f <- tryCatch(sys.frame(1)$ofile, error = function(e) NULL)           # source()
  if (length(f) && nzchar(f[1])) return(normalizePath(file.path(dirname(f[1]), "..")))
  wd <- getwd()                                                                          # line by line
  if (file.exists(file.path(wd, "scripts", "07_figures.R"))) return(normalizePath(wd))
  if (basename(wd) == "scripts") return(normalizePath(file.path(wd, "..")))
  stop("Run from the repo folder (setwd() to reddit-ai-politicization) or source the script by its path.")
}
repo <- find_repo()
cfg_path <- if ("--config" %in% args) args[which(args == "--config") + 1] else file.path(repo, "config", "paths.yaml")
cfg <- if (file.exists(cfg_path)) yaml::read_yaml(cfg_path) else list()
outputs <- if (!is.null(cfg$outputs_root)) cfg$outputs_root else file.path(repo, "outputs")

mc_path <- file.path(outputs, "ai_filter", "latest", "monthly_counts.csv")
adj_path <- file.path(outputs, "ai_filter", "latest", "monthly_counts_adjusted.csv")
if (file.exists(adj_path)) {                # bot and template texts taken out (01b_bot_texts.py)
  mc_path <- adj_path
  cat("Using", adj_path, "(bot texts removed)\n")
}
is_path <- file.path(outputs, "issue_counts", "latest", "issue_monthly.csv")
# 06_issue_counts.py's totals rows: "(all texts)" and "(no category)" since 11 Dec 2026 ("(all AI matches)" and
# "(no issue)" in earlier runs, read the same way). With --scope whole (the default), AI communities extracted whole
# count every post and comment; other subreddits count keyword matches (the `scope` column).
ISS_TOTAL <- "(all texts)"; ISS_NONE <- "(no category)"
read_issues <- function(path, ...) {
  read_csv(path, show_col_types = FALSE, ...) |> rename_with(~ sub("^\ufeff", "", .x)) |>
    mutate(issue = dplyr::recode(issue, "(all AI matches)" = ISS_TOTAL, "(no issue)" = ISS_NONE))
}
if (!file.exists(mc_path)) stop("Not found: ", mc_path, " (run 01_ai_filter.py, or set outputs_root)")

mc <- read_csv(mc_path, show_col_types = FALSE) |>
  rename_with(~ sub("^﻿", "", .x)) |>
  filter(month >= START, month <= END, !subreddit %in% EXCLUDE_FROM_FIGURES) |>
  mutate(date = as.Date(paste0(month, "-01")),
         category = if_else(category == "Local", "State and local", category))   # older runs called it Local

SOURCE <- sub("62 subreddits", paste(n_distinct(mc$subreddit), "subreddits"), SOURCE, fixed = TRUE)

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

sum_cols <- c("submissions", "comments", "ai_submissions", "ai_comments", "ai_comments_outside_ai_threads",
              "data_centre_submissions", "data_centre_comments", "authors", "ai_authors")
add_shares <- function(d) d |>
  mutate(ai_post_pct = 100 * ai_submissions / submissions,
         ai_com_pct = 100 * ai_comments / comments,
         outside_pct = 100 * ai_comments_outside_ai_threads / comments,
         dc_per_100k = 1e5 * (data_centre_comments + data_centre_submissions) / (comments + submissions))

by_cat <- mc |> group_by(category, month, date) |>
  summarise(across(all_of(sum_cols), \(x) sum(x, na.rm = TRUE)), .groups = "drop") |> add_shares()
by_group <- mc |> mutate(group = to_group(category)) |> filter(!is.na(group)) |>
  group_by(group, month, date) |>
  summarise(across(all_of(sum_cols), \(x) sum(x, na.rm = TRUE)), .groups = "drop") |> add_shares()
by_sub <- mc |> add_shares()
size_2026 <- mc |> filter(month >= NOW[1], month <= NOW[2]) |>
  group_by(subreddit, category) |> summarise(users_2026 = median(authors), .groups = "drop")

smooth <- function(d, key, value) d |> arrange(.data[[key]], date) |> group_by(.data[[key]]) |>
  mutate(v = roll3(.data[[value]])) |> ungroup()

cat("Figures ->", out, "\n")

# --------------------------------------------------------------------------- F1 treemap

squarify <- function(values, x, y, w, h) {
  # Squarified treemap (Bruls, Huizing and van Wijk 2000): values sorted largest first fill the
  # rectangle (x, y, w, h) in rows that keep each tile as close to square as possible.
  v <- values / sum(values) * w * h
  out <- matrix(NA_real_, length(v), 4); i <- 1
  worst <- function(row, side) { s <- sum(row); max(side^2 * max(row) / s^2, s^2 / (side^2 * min(row))) }
  while (i <= length(v)) {
    side <- min(w, h); row <- v[i]; j <- i + 1
    while (j <= length(v) && worst(c(row, v[j]), side) <= worst(row, side)) { row <- c(row, v[j]); j <- j + 1 }
    if (w >= h) {                      # a column down the left side
      rw <- sum(row) / h; yy <- y
      for (k in seq_along(row)) { out[i + k - 1, ] <- c(x, yy, rw, row[k] / rw); yy <- yy + row[k] / rw }
      x <- x + rw; w <- w - rw
    } else {                           # a row along the top
      rh <- sum(row) / w; xx <- x
      for (k in seq_along(row)) { out[i + k - 1, ] <- c(xx, y, row[k] / rh, rh); xx <- xx + row[k] / rh }
      y <- y + rh; h <- h - rh
    }
    i <- j
  }
  data.frame(x = out[, 1], y = out[, 2], w = out[, 3], h = out[, 4])
}

TM_W <- 100; TM_H <- 58; TM_IN <- c(12.5, 7.6)          # tile units and figure inches (for label fitting)
pt_x <- TM_W / (TM_IN[1] * 72); pt_y <- TM_H / (TM_IN[2] * 72)      # tile units per point
DARK_TEXT <- c("Work and creative", "Cross-partisan Q&A")
f1_all <- mc |> filter(month >= NOW[1], month <= NOW[2]) |>
  group_by(subreddit, category) |>
  summarise(items = sum(comments + submissions), ai_items = sum(ai_comments + ai_submissions), .groups = "drop") |>
  # the AI discussion set: every post and comment in AI communities, AI-matched ones everywhere else
  mutate(ai_set = ifelse(category == "AI communities", items, ai_items))

# One treemap: area = `measure` (items or ai_items) per subreddit, Jan-Oct 2026, nested in community types
pct1 <- function(x) ifelse(x < 0.05, "<0.1", sprintf("%.1f", x))      # one decimal; tiny shares as <0.1
treemap_fig <- function(measure, with_askreddit, title, what, name, note = NULL, drop_cats = character()) {
  d0 <- f1_all |> filter(!category %in% drop_cats) |> mutate(value = .data[[measure]])
  ask_share <- with(d0, sum(value[category == "General (comparator)"]) / sum(value))
  f1 <- d0 |> filter(value > 0, with_askreddit | category != "General (comparator)")
  cats <- f1 |> group_by(category) |> summarise(value = sum(value), .groups = "drop") |> arrange(desc(value))
  cats <- bind_cols(cats, squarify(cats$value, 0, 0, TM_W, TM_H))
  tiles <- cats |> select(category) |> rowwise() |> reframe(category = category, {
    r <- cats[cats$category == category, ]
    d <- f1[f1$category == category, ] |> arrange(desc(value))
    bind_cols(d |> select(subreddit, value), squarify(d$value, r$x, r$y, r$w, r$h))
  })
  tiles <- tiles |> mutate(
    name = paste0("r/", subreddit),
    size = case_when(w > nchar(name) * 8.5 * 0.55 * pt_x + 1 & h > 2.6 * 8.5 * pt_y ~ 8.5,
                     w > nchar(name) * 6.5 * 0.55 * pt_x + 0.8 & h > 1.4 * 6.5 * pt_y ~ 6.5,
                     TRUE ~ NA_real_),
    label = ifelse(!is.na(size) & h > 2.6 * size * pt_y, paste0(name, "\n", short_lab(value)), name),
    text_col = ifelse(category %in% DARK_TEXT, "grey10", "white"))
  cat_share <- cats |> mutate(lab = paste0(cat_label(category), "  ", pct1(100 * value / sum(value)), "%"))
  subtitle <- paste0("Area = ", what, ", Jan-Oct 2026; legend = share of ", what, ".",
                     if (with_askreddit) "" else paste0(" r/AskReddit (comparator) not shown: ", sprintf("%.1f", 100 * ask_share),
                                                       "% of all ", what, " on its own."))
  p <- ggplot() +
    geom_rect(data = tiles, aes(xmin = x, xmax = x + w, ymin = y, ymax = y + h, fill = category), colour = "white", linewidth = 0.25) +
    geom_rect(data = cats, aes(xmin = x, xmax = x + w, ymin = y, ymax = y + h), fill = NA, colour = "white", linewidth = 1.6) +
    geom_text(data = tiles |> filter(!is.na(size)), aes(x + 0.5, y + 0.6, label = label, size = size / .pt, colour = text_col),
              hjust = 0, vjust = 1, lineheight = 0.9) +
    scale_size_identity() + scale_colour_identity() +
    scale_fill_manual(values = CAT_COLS, breaks = cat_share$category, labels = cat_share$lab, name = NULL) +
    scale_y_reverse(expand = c(0, 0)) + scale_x_continuous(expand = c(0, 0)) +
    theme_void(base_size = 10) +
    theme(plot.title = element_text(face = "bold", size = 12.5), plot.subtitle = element_text(colour = "grey30"),
          plot.caption = element_text(colour = "grey45", size = 7.5, hjust = 0), plot.margin = margin(12, 12, 12, 12),
          legend.position = "right", plot.title.position = "plot", plot.caption.position = "plot") +
    labs(title = title, subtitle = subtitle, caption = if (is.null(note)) SOURCE else paste0(SOURCE, "\n", note))
  save_fig(p, name, w = TM_IN[1] + 2.3, h = TM_IN[2] + 0.9,
           data = tiles |> transmute(category, subreddit, !!paste0(measure, "_jan_oct_2026") := value))
}
treemap_fig("items", FALSE, "Subreddits in the dataset, by community type", "posts and comments", "F1_dataset_treemap")
treemap_fig("items", TRUE, "Subreddits in the dataset, by community type, with r/AskReddit", "posts and comments",
            "F1b_dataset_treemap_with_askreddit")
AI_SET_NOTE <- paste("AI posts and comments: every post and comment in the AI communities, and the posts and comments that",
                     "match the AI keyword filter in all other subreddits.")
treemap_fig("ai_set", FALSE, "Where AI is discussed, by subreddit", "AI posts and comments",
            "F1c_ai_matches_treemap", AI_SET_NOTE)
treemap_fig("ai_set", TRUE, "Where AI is discussed, by subreddit, with r/AskReddit", "AI posts and comments",
            "F1d_ai_matches_treemap_with_askreddit", AI_SET_NOTE)
NON_AI_NOTE <- "AI-matched posts and comments: those that match the AI keyword filter. AI communities not shown."
treemap_fig("ai_items", FALSE, "Where AI is discussed outside the AI communities, by subreddit", "AI-matched posts and comments",
            "F1e_ai_matches_treemap_non_ai_subreddits", NON_AI_NOTE, drop_cats = "AI communities")
treemap_fig("ai_items", TRUE, "Where AI is discussed outside the AI communities, by subreddit, with r/AskReddit",
            "AI-matched posts and comments", "F1f_ai_matches_treemap_non_ai_subreddits_with_askreddit", NON_AI_NOTE,
            drop_cats = "AI communities")

# --------------------------------------------------------------------------- F2 activity

group_lines <- function(d, title, subtitle, log = TRUE, fmt = short_lab) {
  d <- d |> filter(!is.na(v), if (log) v > 0 else TRUE) |>
    mutate(group = factor(group, levels = names(GROUP_COLS)))
  ylim <- if (log) y_log(min(d$v), max(d$v), fmt) else y_linear(max(d$v), fmt)
  ggplot(d, aes(date, v, colour = group, linetype = group)) +
    events() +
    geom_line(linewidth = 0.9) +
    scale_colour_manual(values = GROUP_COLS, name = NULL, drop = TRUE) +
    scale_linetype_manual(values = c("AI communities" = "solid", "Tech" = "solid", "Work and creative" = "solid", "Environment" = "solid", "Politics" = "solid",
                                     "State and local" = "solid", "AskReddit" = "22"), name = NULL, drop = TRUE) +
    x_months() + ylim +
    labs(title = title, subtitle = subtitle, x = NULL, y = NULL, caption = paste(SOURCE, POLITICS_NOTE)) +
    theme_memo()
}

f2 <- by_group |> filter(group %in% c("AI communities", "Politics", "State and local", "AskReddit")) |> smooth("group", "comments")
p <- group_lines(f2, "Comments per month, by community type", "3-month average, log scale")
save_fig(p, "F2_comments_by_type", data = f2 |> select(group, month, comments, comments_3m = v))

# F2b: every community type, including tech, work and creative, and environment
f2b <- by_group |> smooth("group", "comments")
p <- group_lines(f2b, "Comments per month, by community type", "3-month average, log scale")
save_fig(p, "F2b_comments_by_type_all", data = f2b |> select(group, month, comments, comments_3m = v))

# --------------------------------------------------------------------------- F3 and F4 AI share

share_groups <- c("Work and creative", "Environment", "Politics", "State and local", "AskReddit")
f3a <- by_group |> filter(group %in% share_groups) |> smooth("group", "ai_post_pct")
p3a <- group_lines(f3a, "Share of posts that mention AI, by community type", "% of posts, 3-month average", log = FALSE, fmt = pct_lab)
save_fig(p3a, "F3a_ai_share_of_posts", data = f3a |> select(group, month, ai_submissions, submissions, ai_post_pct, pct_3m = v))

f3b <- by_group |> filter(group %in% share_groups) |> smooth("group", "ai_com_pct")
p3b <- group_lines(f3b, "Share of comments that mention AI, by community type", "% of comments, 3-month average", log = FALSE, fmt = pct_lab)
save_fig(p3b, "F3b_ai_share_of_comments", data = f3b |> select(group, month, ai_comments, comments, ai_com_pct, pct_3m = v))

f3 <- bind_rows(f3a |> mutate(measure = "Posts that mention AI (% of posts)"),
                f3b |> mutate(measure = "Comments that mention AI (% of comments)"))
p <- group_lines(f3, "Share of posts and comments that mention AI, by community type", "3-month average", log = FALSE,
                 fmt = pct_lab) +
  facet_wrap(~measure) + theme(panel.spacing = unit(18, "pt"))
save_fig(p, "F3_ai_share_posts_and_comments", w = 12, h = 5.5)

f4 <- by_group |> filter(group %in% share_groups) |> smooth("group", "outside_pct")
p <- group_lines(f4, "Share of comments that mention AI in threads whose post is not about AI, by community type",
                 "% of all comments, 3-month average", log = FALSE, fmt = pct_lab)
save_fig(p, "F4_ai_in_non_ai_threads", data = f4 |> select(group, month, ai_comments_outside_ai_threads, comments, outside_pct, pct_3m = v))

# --------------------------------------------------------------------------- F5 data centers

dc_cats <- c("State and local", "Cross-partisan Q&A", "Politics: general", "Politics: partisan", "Politics: ideological", "General (comparator)")
dc_by_type <- function(cats, name) {
  f5a <- by_cat |> filter(category %in% cats) |> smooth("category", "dc_per_100k") |>
    mutate(category = factor(category, levels = names(CAT_COLS)))
  p <- ggplot(f5a, aes(date, v, colour = category, linetype = category == "General (comparator)")) +
    events() +
    geom_line(linewidth = 0.9) +
    scale_linetype_manual(values = c(`FALSE` = "solid", `TRUE` = "22"), guide = "none") +
    scale_colour_manual(values = CAT_COLS, breaks = names(CAT_COLS), labels = cat_label, name = NULL, drop = TRUE) +
    x_months() + y_linear(max(f5a$v, na.rm = TRUE)) +
    labs(title = "Data center mentions, by community type",
         subtitle = "Posts and comments mentioning data centers, per 100,000 posts and comments, 3-month average",
         x = NULL, y = NULL, caption = SOURCE) +
    theme_memo()
  save_fig(p, name, data = f5a |> select(category, month, dc_per_100k, dc_3m = v))
}
dc_by_type(dc_cats, "F5a_data_centers_by_type")
dc_by_type(c(dc_cats, "Environment"), "F5a2_data_centers_by_type_with_environment")

per_period <- mc |>
  mutate(period = case_when(month >= BEFORE[1] & month <= BEFORE[2] ~ "before",
                            month >= NOW[1] & month <= NOW[2] ~ "2026")) |>
  filter(!is.na(period)) |>
  group_by(subreddit, category, period) |>
  summarise(dc = sum(data_centre_comments + data_centre_submissions), items = sum(comments + submissions), .groups = "drop") |>
  mutate(per_100k = 1e5 * dc / items) |>
  left_join(size_2026, by = c("subreddit", "category"))

sub_lines <- function(subs, title, name, avg = FALSE, avg_label = NULL, note = NULL) {
  d <- by_sub |> filter(subreddit %in% subs) |> smooth("subreddit", "dc_per_100k")
  # avg: the average of the subreddits' rates each month (each subreddit counts once), drawn as a dark grey dashed line
  avg_d <- d |> group_by(date, month) |> summarise(v = mean(v, na.rm = TRUE), .groups = "drop")
  ord <- per_period |> filter(period == "2026", subreddit %in% subs) |> arrange(desc(per_100k)) |> pull(subreddit)
  top_n <- 8                                   # many subreddits: colour the top 8, the rest in grey
  hi <- head(ord, top_n)
  d <- d |> mutate(sub_lab = factor(paste0("r/", subreddit), levels = paste0("r/", ord)), top = subreddit %in% hi)
  n_rest <- length(ord) - length(hi)
  p <- ggplot(d, aes(date, v)) +
    events() +
    geom_line(data = d |> filter(!top), aes(group = sub_lab), colour = "grey80", linewidth = 0.4) +
    geom_line(data = d |> filter(top), aes(colour = sub_lab), linewidth = 0.8) +
    (if (avg) list(geom_line(data = avg_d, aes(linetype = if (is.null(avg_label)) paste0("Average of all ", length(ord), " subreddits") else avg_label),
                             colour = "grey25", linewidth = 1.2),
                   scale_linetype_manual(values = "22", name = NULL),
                   guides(linetype = guide_legend(order = 1, keywidth = unit(26, "pt")), colour = guide_legend(order = 2)))
     else list()) +
    scale_colour_manual(values = setNames(MANY[seq_along(hi)], paste0("r/", hi)),
                        name = if (n_rest > 0) paste0("Highest in 2026 first\n(other ", n_rest, " in grey)") else "Highest in 2026 first") +
    x_months() + y_linear(max(d$v, na.rm = TRUE)) +
    labs(title = title, x = NULL, y = NULL, caption = if (is.null(note)) SOURCE else paste0(SOURCE, "\n", note),
         subtitle = paste0("Per 100,000 posts and comments, 3-month average",
                           if (avg) ". Dashed: the average of the subreddits' rates, each subreddit counted once" else "")) +
    theme_memo() + theme(legend.text = element_text(size = 8.5), legend.title = element_text(size = 8.5, colour = "grey30"))
  save_fig(p, name, w = 10, h = 6, data = bind_rows(d |> select(subreddit, month, dc_per_100k, dc_3m = v),
                                                    if (avg) avg_d |> transmute(subreddit = "(average)", month, dc_3m = v)))
}
sub_bars <- function(subs, title, name, subtitle_extra = "", top_n = NULL, avgs = list(), values = FALSE, note = NULL) {
  # top_n: only the n highest. avgs: vertical dotted reference lines, label = subreddits whose rates are averaged
  # (each counted once). values: print each bar's value. note: an extra caption line.
  d <- per_period |> filter(period == "2026", subreddit %in% subs)
  if (!is.null(top_n)) d <- d |> slice_max(per_100k, n = top_n)
  d <- d |> mutate(sub_lab = reorder(paste0("r/", subreddit), per_100k), category = factor(category, levels = names(CAT_COLS)))
  refs <- tibble(label = names(avgs), v = vapply(avgs, \(s) mean(per_period$per_100k[per_period$period == "2026" & per_period$subreddit %in% s]), 0))
  b <- pretty(c(0, max(c(d$per_100k, refs$v)) * if (values) 1.12 else 1), n = 5)
  p <- ggplot(d, aes(per_100k, sub_lab, fill = category)) +
    geom_col(width = 0.7) +
    (if (values) geom_text(aes(label = comma(round(per_100k))), hjust = -0.15, size = 3.3, colour = "grey25") else NULL) +
    (if (nrow(refs)) list(
      geom_vline(data = refs, aes(xintercept = v), linetype = "22", colour = "grey30", linewidth = 0.6),
      geom_text(data = refs, aes(x = v, y = nrow(d) + 0.75, label = paste0(label, ": ", comma(round(v)))),
                inherit.aes = FALSE, hjust = -0.04, vjust = 0, size = 3.2, colour = "grey25"),
      scale_y_discrete(expand = expansion(add = c(0.6, 1.3))), coord_cartesian(clip = "off")) else NULL) +
    scale_fill_manual(values = CAT_COLS, breaks = names(CAT_COLS), labels = cat_label, name = NULL, drop = TRUE) +
    scale_x_continuous(breaks = b, limits = range(b), labels = comma, expand = c(0, 0)) +
    labs(title = title, subtitle = paste0("Per 100,000 posts and comments", subtitle_extra), x = NULL, y = NULL,
         caption = if (is.null(note)) SOURCE else paste0(SOURCE, "\n", note)) +
    theme_memo() + theme(legend.position = if (length(unique(d$category)) > 1) "top" else "none",
                         legend.justification = "left")
  save_fig(p, name, w = 8.5, h = max(if (values) 4.5 else 5.5, 1.6 + 0.16 * nrow(d)), data = d |> select(subreddit, category, dc, items, per_100k))
}

# State and local, split: one subreddit per state and DC (community_type "Local (state)"), and the local ones
# (cities, r/nova for Northern Virginia, r/TexasPolitics)
state_subs <- unique(mc$subreddit[mc$category == "State and local" & mc$community_type == "Local (state)"])
city_subs <- setdiff(unique(mc$subreddit[mc$category == "State and local"]), state_subs)
n_st <- length(state_subs); n_ci <- length(city_subs)
STATE_AVG <- "Average across states"
STATE_NOTE <- "Average across states: each state's subreddit counted once; includes r/washingtondc (District of Columbia)."
sub_lines(state_subs, "Data center mentions in state subreddits (50 states and DC)", "F5b_data_centers_states_over_time")
sub_lines(state_subs, "Data center mentions in state subreddits (50 states and DC)",
          "F5b2_data_centers_states_over_time_with_average", avg = TRUE, avg_label = STATE_AVG, note = STATE_NOTE)
sub_lines(city_subs, "Data center mentions in local subreddits (cities and regions)", "F5b3_data_centers_local_over_time")
sub_bars(state_subs, "Data center mentions in state subreddits (50 states and DC), Jan-Oct 2026", "F5c_data_centers_states_2026")
sub_bars(state_subs, "Data center mentions in state subreddits, Jan-Oct 2026: top 10 and the average across states",
         "F5c2_data_centers_states_2026_top10", ". Dotted line: average across states.", top_n = 10,
         avgs = setNames(list(state_subs), STATE_AVG), values = TRUE, note = STATE_NOTE)
sub_bars(city_subs, "Data center mentions in local subreddits (cities and regions), Jan-Oct 2026",
         "F5c3_data_centers_local_2026", ". Dotted line: average across states.",
         avgs = setNames(list(state_subs), STATE_AVG), values = TRUE, note = STATE_NOTE)

pol_subs <- size_2026 |> filter(category %in% POLITICS, users_2026 >= MIN_USERS) |> pull(subreddit)
sub_lines(pol_subs, "Data center mentions in political subreddits", "F5d_data_centers_political_over_time")
sub_bars(pol_subs, "Data center mentions in political subreddits, Jan-Oct 2026", "F5e_data_centers_political_2026",
         paste0(". Subreddits with at least ", MIN_USERS, " active users a month."))

# --------------------------------------------------------------------------- F6 r/antiai

ai_focus <- c(antiai = "#882255", ChatGPT = "#1F4E79",                     # highlighted (thick)
              ClaudeAI = "#E69F00", singularity = "#009E73", OpenAI = "#56B4E9", aiwars = "#CC79A7",
              aislop = "#999933")                                                                 # thinner
f6 <- mc |> filter(subreddit %in% names(ai_focus)) |>
  select(subreddit, month, date, authors) |>
  mutate(highlight = subreddit %in% c("antiai", "ChatGPT"),
         sub_lab = factor(paste0("r/", subreddit), levels = paste0("r/", names(ai_focus))))
p <- ggplot(f6, aes(date, authors, colour = sub_lab, linewidth = highlight)) +
  events() +
  geom_line() +
  scale_linewidth_manual(values = c(`TRUE` = 1.3, `FALSE` = 0.7), guide = "none") +
  scale_colour_manual(values = setNames(ai_focus, paste0("r/", names(ai_focus))), name = NULL) +
  x_months() + y_linear(1.1 * max(f6$authors), labels = short_lab) +      # headroom for the event labels
  labs(title = "Active users per month in selected AI subreddits",
       subtitle = "Users who posted or commented at least once that month", x = NULL, y = NULL, caption = SOURCE) +
  theme_memo()
save_fig(p, "F6a_ai_subreddits_active_users", data = f6 |> select(subreddit, month, active_users = authors))

active_oct <- mc |> filter(subreddit %in% c("antiai", "ChatGPT"), month == "2026-10") |>
  transmute(subreddit, measure = "active", value = authors)
snap <- bind_rows(SNAPSHOT, active_oct) |>
  mutate(sub_lab = factor(paste0("r/", subreddit), levels = c("r/antiai", "r/ChatGPT")))
one_bar <- function(m, title, subtitle, source, name) {
  d <- snap |> filter(measure == m)
  b <- pretty(c(0, 1.12 * max(d$value)), n = 5)          # headroom for the value labels
  p <- ggplot(d, aes(sub_lab, value, fill = sub_lab)) +
    geom_col(width = 0.55) +
    geom_text(aes(label = short_lab(value)), vjust = -0.5, size = 3.6) +
    scale_fill_manual(values = c("r/antiai" = "#882255", "r/ChatGPT" = "#1F4E79"), guide = "none") +
    scale_y_continuous(breaks = b, limits = range(b), labels = short_lab, expand = c(0, 0)) +
    labs(title = title, subtitle = subtitle, x = NULL, y = NULL, caption = source) +
    theme_memo()
  save_fig(p, name, w = 5, h = 4.5, data = d)
}
snap_panel <- snap |>
  mutate(panel = factor(c(members = "Members, 18 Nov 2026", visitors = "Weekly visitors, 18 Nov 2026",
                          active = "Active users, Oct 2026")[measure],
                        levels = c("Members, 18 Nov 2026", "Weekly visitors, 18 Nov 2026", "Active users, Oct 2026")))
tops <- snap_panel |> group_by(panel) |> summarise(top = max(pretty(c(0, 1.12 * max(value)))), .groups = "drop")
p <- ggplot(snap_panel, aes(sub_lab, value, fill = sub_lab)) +
  geom_col(width = 0.55) +
  geom_blank(data = tops, aes(x = 1, y = top), inherit.aes = FALSE) +
  geom_text(aes(label = short_lab(value)), vjust = -0.5, size = 3.4) +
  facet_wrap(~panel, scales = "free_y") +
  scale_fill_manual(values = c("r/antiai" = "#882255", "r/ChatGPT" = "#1F4E79"), guide = "none") +
  scale_y_continuous(labels = short_lab, expand = c(0, 0), limits = c(0, NA),
                     breaks = function(l) pretty(c(0, l[2]), n = 5)) +
  labs(title = "r/antiai and r/ChatGPT: members, weekly visitors and active users",
       subtitle = "Members and weekly visitors as shown on each subreddit's page; active users posted or commented in October 2026",
       x = NULL, y = NULL, caption = paste(SNAPSHOT_SOURCE, "Active users:", sub("^Source: ", "", SOURCE))) +
  theme_memo() + theme(panel.spacing = unit(22, "pt"), strip.text = element_text(face = "bold", hjust = 0.5))
save_fig(p, "F6b_antiai_vs_chatgpt_panel", w = 11, h = 4.8, data = snap_panel)
one_bar("members", "Members, r/antiai and r/ChatGPT", "People who have joined the subreddit, 18 Nov 2026",
        SNAPSHOT_SOURCE, "F6c_members")
one_bar("visitors", "Weekly visitors, r/antiai and r/ChatGPT", "As shown on each subreddit's page, 18 Nov 2026",
        SNAPSHOT_SOURCE, "F6d_weekly_visitors")
one_bar("active", "Active users, r/antiai and r/ChatGPT, Oct 2026", "Users who posted or commented at least once in October 2026",
        SOURCE, "F6e_active_users")

# --------------------------------------------------------------------------- F7 issues

if (file.exists(is_path)) {
  PERIODS <- tribble(~period, ~from, ~to,
                     "Before ChatGPT\n(Nov 2021-\nNov 2022)", "2021-11", "2022-11",
                     "Dec 2022-\n2024", "2022-12", "2024-12",
                     "2025", "2025-01", "2025-12",
                     "2026\n(Jan-Oct)", "2026-01", "2026-10")
  f7_cats <- c("Politics: general", "Politics: partisan", "Cross-partisan Q&A", "State and local", "Work and creative", "General (comparator)")
  f7b_cats <- replace(f7_cats, f7_cats == "General (comparator)", "Environment")     # F7b: Environment in AskReddit's place
  f7c_cats <- c("Politics", "Work and creative", "Environment", "State and local")  # F7c: one row; Politics = all four political types
  f7_all_cats <- union(f7_cats, f7b_cats)
  f7_levels <- union(f7_all_cats, f7c_cats)
  iss_raw <- read_issues(is_path) |>
    filter(!subreddit %in% EXCLUDE_FROM_FIGURES) |>
    mutate(category = if_else(category == "Local", "State and local", category), period = NA_character_)
  for (i in seq_len(nrow(PERIODS))) iss_raw$period[iss_raw$month >= PERIODS$from[i] & iss_raw$month <= PERIODS$to[i]] <- PERIODS$period[i]
  specials <- c(ISS_TOTAL, ISS_NONE)
  unknown <- setdiff(unique(iss_raw$issue), c(ISSUES$issue, specials))
  if (length(unknown)) cat("  note: issues not in ISSUES (shown by their id):", paste(unknown, collapse = ", "),
                           "\n  (counts from an older issue list? rerun 06_issue_counts.py)\n")
  iss <- iss_raw |> filter(category %in% c(f7_all_cats, POLITICS), !is.na(period)) |>
    group_by(category, period, issue) |> summarise(n = sum(posts + comments), .groups = "drop")
  iss <- bind_rows(iss, iss |> filter(category %in% POLITICS) |> group_by(period, issue) |>
                     summarise(n = sum(n), .groups = "drop") |> mutate(category = "Politics"))   # disjoint subreddits, so sums are exact
  totals <- iss |> filter(issue == ISS_TOTAL) |> select(category, period, ai_matches = n)
  now_lab <- PERIODS$period[4]
  PALETTE <- c("#5B7FA6", "#D8B26E", "#6FA58C", "#C397B0", "#9DBFD8", "#C98B6B", "#A89A7C", "#8F7391", "#B9C47A", "#E39A8C")

  top_issues <- function(m) m |> filter(period == now_lab, category %in% f7_cats) |>
    left_join(totals, by = c("category", "period")) |> group_by(issue) |> summarise(s = mean(n / ai_matches)) |>
    arrange(desc(s)) |> pull(issue)
  # colors follow the version with every issue, so an issue keeps its color in both versions
  all_mentions <- iss |> filter(!issue %in% specials)
  highlight_all <- all_mentions |> filter(period == now_lab) |> group_by(category) |> slice_max(n, n = 1, with_ties = FALSE)
  keep_all <- head(unique(c(highlight_all$issue[highlight_all$category %in% f7_cats], top_issues(all_mentions))), TOP_N)
  base_cols <- setNames(PALETTE[seq_along(keep_all)], keep_all)

  f7_version <- function(excl, suffix, version_note) {
    mentions <- iss |> filter(!issue %in% c(specials, excl))
    none <- iss |> filter(issue == ISS_NONE) |> select(category, period, no_issue = n)
    # The highlighted issue in each group: its most mentioned issue in 2026 (bottom of each bar)
    highlight <- mentions |> filter(period == now_lab) |> group_by(category) |> slice_max(n, n = 1, with_ties = FALSE) |>
      select(category, highlight = issue)
    keep <- head(unique(c(highlight$highlight[highlight$category %in% f7_cats], top_issues(mentions))), TOP_N)
    cols <- base_cols[intersect(keep, names(base_cols))]
    free <- setdiff(PALETTE, cols)                                     # new issues take the colors left free
    new <- setdiff(keep, names(cols))
    cols <- c(cols, setNames(free[seq_along(new)], new))[keep]
    ISSUE_COLS <- c(setNames(cols, issue_label(keep)), "Other issues" = "grey86")
    light <- names(ISSUE_COLS)[colSums(col2rgb(ISSUE_COLS) * c(0.299, 0.587, 0.114)) > 165]   # dark text on light fills

    f7 <- mentions |> mutate(issue = ifelse(issue %in% keep, issue, "Other issues")) |>
      group_by(category, period, issue) |> summarise(n = sum(n), .groups = "drop") |>
      left_join(highlight, by = "category") |>
      group_by(category, period) |> mutate(share = 100 * n / sum(n)) |> ungroup() |>
      mutate(order = case_when(issue == highlight ~ 0, issue == "Other issues" ~ 99, TRUE ~ match(issue, keep))) |>
      arrange(category, period, order) |>
      group_by(category, period) |> mutate(ymax = cumsum(share), ymin = ymax - share) |> ungroup() |>
      left_join(totals, by = c("category", "period")) |> left_join(none, by = c("category", "period")) |>
      mutate(is_highlight = issue == highlight,
             issue = ifelse(issue == "Other issues", issue, issue_label(issue)),
             period = factor(period, levels = PERIODS$period), x = as.integer(period),
             cat_lab = factor(cat_label(category), levels = cat_label(f7_levels)),
             issue = factor(issue, levels = names(ISSUE_COLS)))
    bar_notes <- f7 |> distinct(cat_lab, category, period, x, ai_matches, no_issue) |>
      mutate(note = ifelse(is.na(no_issue), paste0("n = ", comma(ai_matches)),
                           paste0("n = ", comma(ai_matches), "\nno issue: ", round(100 * no_issue / ai_matches), "%")))
    cap <- paste(SOURCE, "One text can mention several issues; bars divide all issue mentions.",
                 "Above each bar: AI matches and the share mentioning none of the issues.", paste0(ISSUE_LIST, "."), version_note)

    f7_plot <- function(d, notes, title, base = 10) {
      ggplot(d) +
        geom_rect(aes(xmin = x - 0.38, xmax = x + 0.38, ymin = ymin, ymax = ymax, fill = issue),
                  colour = "white", linewidth = 0.25) +
        geom_rect(data = d |> filter(is_highlight), aes(xmin = x - 0.38, xmax = x + 0.38, ymin = ymin, ymax = ymax),
                  fill = NA, colour = "black", linewidth = 0.5) +
        geom_text(data = d |> filter(share >= 5), aes(x, (ymin + ymax) / 2, label = paste0(round(share), "%"),
                  colour = issue %in% light),
                  size = base * 0.25, fontface = "bold", show.legend = FALSE) +
        scale_colour_manual(values = c(`TRUE` = "grey15", `FALSE` = "white"), guide = "none") +
        geom_text(data = notes, aes(x, 101.5, label = note), vjust = 0, size = base * 0.24, colour = "grey30", lineheight = 0.9) +
        scale_fill_manual(values = ISSUE_COLS, name = NULL, drop = FALSE) +
        scale_x_continuous(breaks = seq_along(PERIODS$period), labels = PERIODS$period, expand = expansion(add = 0.5)) +
        scale_y_continuous(breaks = seq(0, 100, 25), limits = c(0, 100), oob = oob_keep, labels = \(x) paste0(x, "%"), expand = c(0, 0)) +
        coord_cartesian(clip = "off") +
        labs(title = title,
             subtitle = paste0("Share of issue mentions in AI-matched posts and comments; the ", TOP_N,
                               " most mentioned issues in color. Outlined: the group's most mentioned issue in 2026."),
             x = NULL, y = NULL, caption = paste(strwrap(cap, width = if (base >= 11) 140 else 220), collapse = "\n")) +
        theme_memo(base) + theme(plot.subtitle = element_text(margin = margin(b = 30)), legend.position = "right",
                                 axis.text.x = element_text(size = base - 2, lineheight = 0.9),
                                 strip.text = element_text(face = "bold", hjust = 0, size = base + 0.5, margin = margin(b = 30)))
    }
    to_data <- function(d) d |> transmute(category, period = gsub("\n", " ", period), issue, mentions = n,
                                          share = round(share, 1), ai_matches, no_issue)
    title <- paste0("Issues mentioned in AI discussions, by community type and period",
                    if (length(excl)) ", without AI companies and models" else "")
    for (v in list(list(cats = f7_cats, name = "F7_issues_by_type"), list(cats = f7b_cats, name = "F7b_issues_by_type_environment"))) {
      d <- f7 |> filter(category %in% v$cats) |> mutate(cat_lab = factor(as.character(cat_lab), levels = cat_label(v$cats)))
      notes <- bar_notes |> filter(category %in% v$cats) |> mutate(cat_lab = factor(as.character(cat_lab), levels = cat_label(v$cats)))
      p <- f7_plot(d, notes, title) +
        facet_wrap(~cat_lab, ncol = 3) + theme(panel.spacing.y = unit(20, "pt"), panel.spacing.x = unit(14, "pt"),
                                              plot.subtitle = element_text(margin = margin(b = 8)))
      save_fig(p, paste0(v$name, suffix), w = 14, h = 10, data = to_data(d))
    }
    # F7c: four groups on one row, legend underneath
    d <- f7 |> filter(category %in% f7c_cats) |>
      mutate(cat_lab = factor(ifelse(category == "Politics", "Politics (all political subreddits)", as.character(cat_lab)),
                              levels = c("Politics (all political subreddits)", cat_label(f7c_cats[-1]))))
    notes <- bar_notes |> filter(category %in% f7c_cats) |>
      mutate(cat_lab = factor(ifelse(category == "Politics", "Politics (all political subreddits)", as.character(cat_lab)),
                              levels = levels(d$cat_lab)))
    p <- f7_plot(d, notes, title) +
      facet_wrap(~cat_lab, nrow = 1) +
      labs(caption = paste(strwrap(paste(cap, POLITICS_NOTE), width = 230), collapse = "\n")) +
      guides(fill = guide_legend(nrow = 2, byrow = TRUE)) +
      theme(legend.position = "bottom", legend.text = element_text(size = 10), legend.key.width = unit(16, "pt"),
            panel.spacing.x = unit(14, "pt"), plot.subtitle = element_text(margin = margin(b = 8)))
    save_fig(p, paste0("F7c_issues_four_groups", suffix), w = 17, h = 7.5, data = to_data(d))

    for (c in union(f7_all_cats, "Politics")) {
      slug <- gsub("[^a-z]+", "_", tolower(cat_label(c)))
      p <- f7_plot(f7 |> filter(category == c), bar_notes |> filter(category == c),
                   paste0("Issues mentioned in AI discussions: ", cat_label(c), ", by period",
                          if (length(excl)) ", without AI companies and models" else ""), base = 11)
      save_fig(p, paste0("F7_issues_", sub("_$", "", slug), suffix), w = 9, h = 6)
    }
  }
  f7_version(character(), "", "")
  f7_version(BROAD_ISSUE, "_excl_ai_companies",
             "AI companies and models left out of the bars; 'no issue' above each bar is as in the version with them.")

  # F7d: every issue by community type, Jan-Oct 2026: share of AI-matched posts and comments mentioning it
  grp_levels <- c("AI communities", "Tech", "Work and creative", "Environment", "Politics", "State and local", "AskReddit")
  g26 <- iss_raw |> filter(month >= NOW[1], month <= NOW[2]) |> mutate(group = to_group(category)) |> filter(!is.na(group)) |>
    group_by(group, issue) |> summarise(n = sum(posts + comments), .groups = "drop")
  g_tot <- g26 |> filter(issue == ISS_TOTAL) |> select(group, ai_matches = n)
  g26 <- g26 |> filter(!issue %in% specials) |> complete(group, issue, fill = list(n = 0)) |>
    left_join(g_tot, by = "group") |> mutate(pct = 100 * n / ai_matches, label = issue_label(issue))
  ord <- g26 |> group_by(label) |> summarise(s = sum(n) / sum(ai_matches)) |> arrange(s) |> pull(label)
  g26 <- g26 |> mutate(label = factor(label, levels = ord), group = factor(group, levels = grp_levels),
                       grp_lab = factor(paste0(group, "\n(n = ", short_lab(ai_matches), ")"),
                                        levels = unique(paste0(group, "\n(n = ", short_lab(ai_matches), ")")[order(group)])),
                       txt = ifelse(pct >= 9.95, sprintf("%.0f", pct), sprintf("%.1f", pct)))
  top <- max(g26$pct, na.rm = TRUE)
  p <- ggplot(g26, aes(grp_lab, label, fill = pct)) +
    geom_tile(colour = "white", linewidth = 0.6) +
    geom_text(aes(label = txt, colour = pct > top * 0.55), size = 3) +
    scale_colour_manual(values = c(`TRUE` = "white", `FALSE` = "grey15"), guide = "none") +
    scale_fill_gradient(low = "#F3F6FA", high = "#1F4E79", limits = c(0, top), labels = \(x) paste0(x, "%"), name = "% of AI\nmatches") +
    scale_x_discrete(position = "top") +
    labs(title = "Issues mentioned in AI discussions, by community type, Jan-Oct 2026",
         subtitle = "Share of AI-matched posts and comments mentioning each issue; issues ordered by their share across all groups",
         x = NULL, y = NULL,
         caption = paste(strwrap(paste(SOURCE, "One text can mention several issues, so columns can add to more than 100%.",
                                       paste0(ISSUE_LIST, "."), POLITICS_NOTE), width = 150), collapse = "\n")) +
    theme_memo(10) + theme(axis.line = element_blank(), axis.ticks = element_blank(), axis.text.x.top = element_text(lineheight = 0.9))
  save_fig(p, "F7d_issues_heatmap_by_type", w = 10.5, h = 8.5,
           data = g26 |> transmute(group, issue, label, mentions = n, ai_matches, pct = round(pct, 2)))
} else {
  cat("  F7 skipped: ", is_path, " not found (run 06_issue_counts.py)\n")
}

# --------------------------------------------------------------------------- F8 issue content in AI discussions

if (file.exists(is_path)) {
  big5 <- c("AI communities", "Work and creative", "Environment", "Politics", "State and local", "AskReddit")
  tint <- function(col, amount = 0.6) {               # lighter version of a color
    m <- col2rgb(col) / 255; rgb(t(m + (1 - m) * amount))
  }
  SPLIT <- c(issue = "Names at least one issue", none = "No clear issue content")
  f8_version <- function(none_row, suffix, n_issues, examples, note) {
    raw <- read_issues(is_path)
    wh <- if ("scope" %in% names(raw)) sort(unique(raw$subreddit[raw$scope == "whole"])) else character()
    if (length(wh)) note <- paste0(note, " Keyword matches, except AI communities extracted whole (r/",
                                   paste(wh, collapse = ", r/"), "): every post and comment.")
    if (!none_row %in% raw$issue) {
      cat("  F8a", suffix, "skipped: no", none_row, "rows (rerun 06_issue_counts.py)\n")
      return(invisible())
    }
    ni <- raw |> filter(!subreddit %in% EXCLUDE_FROM_FIGURES) |>
      mutate(category = if_else(category == "Local", "State and local", category)) |>
      filter(month >= NOW[1], month <= NOW[2], issue %in% c(ISS_TOTAL, none_row)) |>
      mutate(issue = ifelse(issue == none_row, "none", "ai_matches")) |>
      group_by(subreddit, category, issue) |> summarise(n = sum(posts + comments), .groups = "drop") |>
      pivot_wider(names_from = issue, values_from = n, values_fill = 0) |>
      mutate(group = to_group(category)) |> filter(group %in% big5)
    f8a <- ni |> group_by(group) |> summarise(ai_matches = sum(ai_matches), none = sum(none), .groups = "drop") |>
      mutate(issue = ai_matches - none) |>
      pivot_longer(c(issue, none), names_to = "part", values_to = "n") |>
      mutate(pct = 100 * n / ai_matches, part = factor(SPLIT[part], levels = rev(SPLIT)),   # issue content stacks first (left)
             group = factor(group, levels = rev(big5)),
             fill = ifelse(part == SPLIT["issue"], GROUP_COLS[as.character(group)], tint(GROUP_COLS[as.character(group)])))
    p <- ggplot(f8a, aes(pct, group)) +
      geom_col(aes(fill = fill, group = part), width = 0.65, colour = "white", linewidth = 0.4) +
      geom_text(aes(label = paste0(round(pct), "%"), colour = part == SPLIT["issue"], group = part),
                position = position_stack(vjust = 0.5), size = 3.6, fontface = "bold") +
      scale_fill_identity() +
      scale_colour_manual(values = c(`TRUE` = "white", `FALSE` = "grey15"), guide = "none") +
      scale_x_continuous(breaks = seq(0, 100, 20), limits = c(0, 100), labels = \(x) paste0(x, "%"), expand = c(0, 0)) +
      labs(title = "Issue content in AI posts and comments, by community type, Jan-Oct 2026",
           subtitle = paste0("Darker: names at least one of the ", n_issues, " issues (", examples, ", ...). ",
                             "Lighter: no clear issue content."),
           x = NULL, y = NULL,
           caption = paste0(SOURCE, "\n", POLITICS_NOTE, " ", ISSUE_LIST, ".", note)) +
      theme_memo() + theme(plot.margin = margin(6, 18, 6, 6))
    save_fig(p, paste0("F8a_issue_content_by_type", suffix), w = 9.5, h = 4.8,
             data = f8a |> transmute(group, part, n, pct = round(pct, 1), ai_matches))
  }
  n_all <- length(setdiff(unique(read_issues(is_path, col_select = "issue")$issue), c(ISS_TOTAL, ISS_NONE)))
  f8_version(ISS_NONE, "", n_all, "jobs, data centers, politicians", "")

  # F8b (no issue content by subreddit) dropped 24 Nov 2026: too dense to read; F8a carries the point.
} else {
  cat("  F8 skipped: ", is_path, " not found (run 06_issue_counts.py)\n")
}

# --------------------------------------------------------------------------- F9 bot and moderator texts removed

if ("bot_comments" %in% names(mc)) {
  # Filter version 2: bot accounts are left out of every count (bot_comments says how many)
  f9a <- mc |> group_by(subreddit, category) |>
    summarise(bot = sum(bot_comments), kept = sum(comments), .groups = "drop") |>
    mutate(all = bot + kept, pct = 100 * bot / all) |>
    filter(bot >= 1000) |> slice_max(pct, n = 20) |>
    mutate(sub_lab = reorder(paste0("r/", subreddit), pct), category = factor(category, levels = names(CAT_COLS)))
  top <- max(pretty(c(0, max(f9a$pct) * 1.25)))
  p <- ggplot(f9a, aes(pct, sub_lab, fill = category)) +
    geom_col(width = 0.7) +
    geom_text(aes(label = paste0(short_lab(bot), " of ", short_lab(all))), hjust = -0.08, size = 2.9, colour = "grey25") +
    scale_fill_manual(values = CAT_COLS, breaks = names(CAT_COLS), labels = cat_label, name = NULL, drop = TRUE) +
    scale_x_continuous(breaks = pretty(c(0, top)), limits = c(0, top), labels = \(x) paste0(x, "%"), expand = c(0, 0)) +
    labs(title = "Comments by bot accounts, by subreddit, Nov 2021-Oct 2026",
         subtitle = "Left out of all counts. 20 subreddits with the highest share (at least 1,000 bot comments); labels: bot comments of all comments",
         x = NULL, y = NULL,
         caption = paste0(SOURCE, "\nBot accounts: AutoModerator and usernames ending in 'bot'.")) +
    theme_memo() + theme(legend.position = "top", legend.justification = "left")
  save_fig(p, "F9a_bot_accounts_by_subreddit", w = 10, h = 6.5,
           data = f9a |> transmute(category, subreddit, bot_comments = bot, all_comments = all, pct_bot = round(pct, 2)))

  # moderator templates and repeated texts from ordinary accounts (01b_bot_texts.py)
  if (all(c("bot_ai_comments", "bot_ai_posts") %in% names(mc))) {
    f9b <- mc |> group_by(subreddit, category) |>
      summarise(templ = sum(bot_ai_comments + bot_ai_posts), ai = sum(ai_comments + ai_submissions), .groups = "drop") |>
      mutate(pct = 100 * templ / (templ + ai)) |> slice_max(templ, n = 15) |>
      mutate(sub_lab = reorder(paste0("r/", subreddit), templ), category = factor(category, levels = names(CAT_COLS)))
    p <- ggplot(f9b, aes(templ, sub_lab, fill = category)) +
      geom_col(width = 0.7) +
      geom_text(aes(label = paste0(short_lab(templ), " (", round(pct, 1), "% of AI matches)")), hjust = -0.05, size = 2.9, colour = "grey25") +
      scale_fill_manual(values = CAT_COLS, breaks = names(CAT_COLS), labels = cat_label, name = NULL, drop = TRUE) +
      scale_x_continuous(limits = c(0, max(f9b$templ) * 1.45), labels = short_lab, expand = c(0, 0)) +
      labs(title = "AI-matched texts removed as moderator templates or repeated texts, by subreddit, Nov 2021-Oct 2026",
           subtitle = "Posted from ordinary accounts (bot accounts are already left out). 15 subreddits with the most",
           x = NULL, y = NULL,
           caption = paste0(SOURCE, "\nFound by bot wording or as long texts repeated 25+ times in a subreddit (01b_bot_texts.py).")) +
      theme_memo() + theme(legend.position = "top", legend.justification = "left")
    save_fig(p, "F9b_templates_by_subreddit", w = 10, h = 6,
             data = f9b |> transmute(category, subreddit, template_texts = templ, ai_matches = ai, pct = round(pct, 2)))
  }
} else if (all(c("bot_ai_comments", "bot_ai_posts") %in% names(mc))) {
  cat("  F9 skipped: these counts are from filter version 1 (see the 20 Nov figure run for F9)\n")
} else {
  cat("  F9 skipped: run 01b_bot_texts.py for the bot-adjusted counts\n")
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
