# =============================================================================
# 11 - Figures for the public opinion paper, from 03_networks.py and 08_migration.py (version 2, 2 Dec 2026)
#
#   source("scripts/11_network_figures.R")              # in RStudio, from the .Rproj
#   Rscript scripts/11_network_figures.R --config config/paths.yaml
#
# Reads only the aggregate tables in outputs/networks/ and outputs/migration/ (no IDs). Each figure is saved as PNG
# and PDF with the table behind it (<name>_data.csv) in outputs/figures/networks/<run id>/.
#
# Conventions
#   - Most figures are drawn once per forum (<name>_<forum>); comparisons across forums say so in the title.
#   - Each forum's series starts at its first quarter with 100+ users (r/antiai: 2025), so near-empty early quarters
#     are not drawn. The window's partial quarters (2021Q4: Nov-Dec; 2026Q4: Oct only) are left out.
#   - Tiers, defined on every figure that uses them, per user and quarter in the forum:
#       one-off 1 post or comment; occasional 2-4; regular 5+ in at least 2 of the quarter's 3 months.
#   - Community groups: the four political types are combined as "Politics"; r/AskReddit is named; "Outside the
#     150-subreddit sample" = no activity in the sample's other subreddits (not "new to Reddit").
#   - Cells 08 blanked (fewer than 10 users) count as 0 in sums.
#
# Structure of the forums
#   N1_<forum>   who participates and who writes: share of users and of comments by tier, by quarter
#   N2           users by tier, by quarter (three forums; scales differ)
#   N3           subreddits sharing the most users with each forum (Jaccard), latest four quarters
#   N3b_<forum>  Jaccard similarity over time with the forum's closest subreddits
#   N4           methods note: share of comments in threads too large for the co-participation network
#   P1_<forum>   distribution of participation: users and their posts and comments by activity band
# Newcomers
#   M1_<forum>   where each quarter's newcomers were active in the 6 months before, by community group
#   M2a          newcomers active again within 3 months (three forums)
#   M2b          newcomers who became regulars in a later quarter (three forums)
#   M3a          share of each month's commenters who are new to the forum (three forums)
#   M3b          share of each month's commenters with a single post or comment in the forum in the whole window
#   M3c          share of each tier's comments in the month's most popular threads (top 1%)
#   M9_<forum>   today's regulars worked back: when they first took part and how active they were then
# Where else participants are active
#   M4           overview: share of each forum's users active in each community group, by tier, latest 2 quarters
#   M4_<forum>   the same, the forum's first two full quarters vs its latest two
#   M4b_<forum>  the subreddits most over-represented among the forum's users ("lift": share of forum users active
#                there / share of all sample users active there), latest 2 quarters
#   M5_<forum>   concurrent participation by community group over time; M5b_<forum> with AI-matched activity only
#   M6_<forum>   share of each subreddit's regulars who drop into the forum (one-off or occasional there)
#   M7_<forum>   post flairs by tier: shares of comments, posts and users, latest 2 quarters
# Concentration and crossposts
#   M8a, M8b     Gini coefficient and top-10% share of posts and comments, by month, forums and comparison subreddits
#   M10_<forum>  crossposts into the forum by quarter and source (for the crosspost analysis to come)
#
# Packages: install.packages(c("ggplot2", "dplyr", "tidyr", "readr", "scales", "yaml"))
# =============================================================================

suppressPackageStartupMessages({
  library(ggplot2); library(dplyr); library(tidyr); library(readr); library(scales); library(yaml)
})

args <- commandArgs(trailingOnly = TRUE)
cfg_path <- if ("--config" %in% args) args[match("--config", args) + 1] else "config/paths.yaml"
paths <- yaml::read_yaml(cfg_path)
outputs <- if (is.null(paths$outputs_root)) "outputs" else paths$outputs_root
net_dir <- file.path(outputs, "networks"); mig_dir <- file.path(outputs, "migration")
run_id <- format(Sys.time(), "%Y%m%d_%H%M%S")
out <- file.path(outputs, "figures", "networks", run_id)
dir.create(out, recursive = TRUE, showWarnings = FALSE)

FORUMS <- c("antiai", "technology", "accelerate")
FL <- c(antiai = "r/antiai", technology = "r/technology", accelerate = "r/accelerate")
FORUM_COLS <- c("r/antiai" = "#882255", "r/technology" = "#4477AA", "r/accelerate" = "#DDAA33")
TIER_COLS <- c("one-off" = "#C8C8C8", "occasional" = "#88CCEE", "regular" = "#1F4E79")
TIER_LAB <- c("one-off" = "One-off: 1 post or comment in the quarter",
              "occasional" = "Occasional: 2-4",
              "regular" = "Regular: 5+, in 2+ months of the quarter")
OUTSIDE <- "Outside the 150-subreddit sample"
GROUP_COLS <- c("AI communities" = "#882255", "Politics" = "#1F4E79", "Tech" = "#CC6677", "Work and creative" = "#DDAA33",
                "Environment" = "#44AA99", "State and local" = "#E07B39", "AskReddit" = "#444444", "Other" = "#AA4499",
                "Outside the 150-subreddit sample" = "#BBBBBB")
CAT_COLS <- c("AI communities" = "#882255", "Tech" = "#CC6677", "Work and creative" = "#DDAA33", "Environment" = "#44AA99",
              "Mental health" = "#AA4499", "Politics: ideological" = "#117733", "Cross-partisan Q&A" = "#88CCEE",
              "Politics: general" = "#1F4E79", "Politics: partisan" = "#4477AA", "State and local" = "#E07B39",
              "AskReddit" = "#444444")
relabel <- function(x) recode(x, "General (comparator)" = "AskReddit", "none in the sample" = OUTSIDE)
SIX <- c("AI communities", "Politics", "Tech", "Work and creative", "Environment", "State and local")
SOURCE <- "Source: Reddit (Arctic Shift archive), 150 subreddits, Nov 2021-Oct 2026; pseudonymous user tables, aggregates only."
PARTIAL <- c("2021Q4", "2026Q4")
EXCLUDE <- c("mentalhealth")
MIN_USERS <- 100
LINE8 <- c("#882255", "#1F4E79", "#DDAA33", "#44AA99", "#CC6677", "#117733", "#E07B39", "#444444")

theme_memo <- function(base = 11) {
  theme_minimal(base_size = base) +
    theme(plot.title = element_text(face = "bold", size = base + 1.5), plot.subtitle = element_text(colour = "grey30"),
          plot.caption = element_text(colour = "grey45", size = base - 3, hjust = 0),
          plot.title.position = "plot", plot.caption.position = "plot",
          axis.line = element_line(colour = "black", linewidth = 0.4), axis.ticks = element_line(colour = "black", linewidth = 0.4),
          axis.text = element_text(colour = "grey15"), panel.grid = element_blank(), legend.position = "right",
          strip.text = element_text(face = "bold", hjust = 0), plot.margin = margin(6, 24, 6, 6))
}
made <- character()
save_fig <- function(p, name, w = 9, h = 5.5, data = NULL) {
  ggsave(file.path(out, paste0(name, ".png")), p, width = w, height = h, dpi = 300, bg = "white")
  ggsave(file.path(out, paste0(name, ".pdf")), p, width = w, height = h, bg = "white")
  if (!is.null(data)) write_csv(data, file.path(out, paste0(name, "_data.csv")))
  made <<- c(made, name); cat("  ", name, "\n")
}
read_if <- function(dir, f) {
  p <- file.path(dir, f)
  if (!file.exists(p)) { cat("  (missing ", f, ": figures from it skipped)\n", sep = ""); return(NULL) }
  read_csv(p, show_col_types = FALSE)
}
cap <- function(...) paste(strwrap(paste(...), width = 170), collapse = "\n")
q_date <- function(q) as.Date(paste0(substr(q, 1, 4), "-", sprintf("%02d", (as.integer(substr(q, 6, 6)) - 1) * 3 + 1), "-01"))
q_of_month <- function(m) paste0(substr(m, 1, 4), "Q", (as.integer(substr(m, 6, 7)) - 1) %/% 3 + 1)
m_date <- function(m) as.Date(paste0(m, "-01"))
x_quarters <- function(dates) {
  r <- range(dates, na.rm = TRUE)
  br <- seq(r[1], r[2], by = "3 months")
  if (length(br) > 12) br <- br[format(br, "%m") %in% c("01", "07")]          # long series: Q1 and Q3 labelled
  scale_x_date(breaks = br, labels = function(d) paste0("Q", (as.integer(format(d, "%m")) - 1) %/% 3 + 1, "\n", format(d, "%Y")),
               expand = expansion(mult = 0.03))
}
x_months <- function(dates) {
  r <- range(dates, na.rm = TRUE)
  first <- as.Date(format(r[1], "%Y-%m-01"))
  while (!format(first, "%m") %in% c("01", "04", "07", "10")) first <- seq(first, by = "1 month", length.out = 2)[2]
  br <- seq(first, r[2], by = "3 months")
  if (length(br) > 12) br <- br[format(br, "%m") %in% c("01", "07")]
  scale_x_date(breaks = br, labels = function(d) format(d, "%b\n%Y"), expand = expansion(mult = 0.02))
}
last_n <- function(qs, n) tail(sort(setdiff(unique(qs), PARTIAL)), n)
period_lab <- function(qs) if (length(qs) == 1) qs else paste(qs[1], "to", tail(qs, 1))

tiers <- read_if(net_dir, "tiers_summary.csv")
overlap <- read_if(net_dir, "subreddit_overlap.csv")
copart <- read_if(net_dir, "coparticipation_summary.csv")
breadth <- read_if(net_dir, "breadth_summary.csv")
origins <- read_if(mig_dir, "cohort_origins_groups.csv")
cohorts <- read_if(mig_dir, "cohorts.csv")
feed <- read_if(mig_dir, "feed_signatures.csv")
cgroups <- read_if(mig_dir, "concurrent_groups.csv")
conc_sub <- read_if(mig_dir, "concurrent.csv")
carried <- read_if(mig_dir, "carried_in.csv")
conc <- read_if(mig_dir, "concentration.csv")
xposts <- read_if(mig_dir, "crossposts.csv")
pdist <- read_if(mig_dir, "participation_distribution.csv")
rorig <- read_if(mig_dir, "regulars_origins.csv")
ttier <- read_if(mig_dir, "top_threads_by_tier.csv")
ftier <- read_if(mig_dir, "flairs_by_tier.csv")
cat("Figures to", out, "\n")

# ---- each forum's first quarter with 100+ users
start_q <- setNames(rep(NA_character_, length(FORUMS)), FORUMS)
if (!is.null(tiers)) {
  st <- tiers |> mutate(f = tolower(subreddit)) |> filter(f %in% FORUMS, !quarter %in% PARTIAL) |>
    group_by(f, quarter) |> summarise(users = sum(users), .groups = "drop") |> filter(users >= MIN_USERS) |>
    group_by(f) |> summarise(q = min(quarter))
  start_q[st$f] <- st$q
}
keep_q <- function(f, q) !is.na(start_q[f]) & q >= start_q[f] & !q %in% PARTIAL
keep_m <- function(f, m) !is.na(start_q[f]) & q_of_month(m) >= start_q[f] & m < "2026-10"
cat("  series start:", paste(names(start_q), start_q, collapse = "; "), "\n")

# =============================================================== N: structure
if (!is.null(tiers)) {
  d <- tiers |> mutate(f = tolower(subreddit)) |> filter(f %in% FORUMS) |> filter(keep_q(f, quarter)) |>
    select(f, quarter, tier, users, comments) |>
    complete(nesting(f, quarter), tier = names(TIER_COLS), fill = list(users = 0, comments = 0)) |>
    group_by(f, quarter) |> mutate(`Share of users` = users / sum(users), `Share of comments` = comments / sum(comments)) |>
    ungroup() |> mutate(date = q_date(quarter), tier = factor(tier, levels = names(TIER_COLS)))
  for (f in FORUMS) {
    df <- d |> filter(f == !!f) |> pivot_longer(c(`Share of users`, `Share of comments`), names_to = "measure") |>
      mutate(measure = factor(measure, levels = c("Share of users", "Share of comments")))
    if (!nrow(df)) next
    p <- ggplot(df, aes(date, value, fill = tier)) + geom_area(position = "stack", colour = "white", linewidth = 0.2) +
      facet_wrap(~measure, nrow = 1) + x_quarters(df$date) +
      scale_y_continuous(labels = percent, expand = c(0, 0)) + scale_fill_manual(values = TIER_COLS, labels = TIER_LAB, name = NULL) +
      labs(title = sprintf("%s: who takes part, and who writes the comments", FL[f]),
           subtitle = "Participants by how active they were in the forum that quarter", x = NULL, y = NULL,
           caption = cap(SOURCE)) +
      theme_memo() + theme(legend.position = "bottom", panel.spacing = unit(22, "pt"))
    save_fig(p, paste0("N1_tiers_", f), w = 10, h = 5, data = df |> select(quarter, tier, users, comments, measure, value))
  }
  p <- ggplot(d |> mutate(forum = factor(FL[f], levels = FL)), aes(date, users, colour = tier)) + geom_line(linewidth = 0.9) +
    facet_wrap(~forum, nrow = 1, scales = "free") + x_quarters(d$date) +
    scale_y_continuous(labels = label_comma(), limits = c(0, NA)) + scale_colour_manual(values = TIER_COLS, labels = TIER_LAB, name = NULL) +
    labs(title = "Participants by tier, three forums", subtitle = "Users per quarter (scales differ by forum)",
         x = NULL, y = "Users", caption = cap(SOURCE, "Each forum starts at its first quarter with 100+ users.")) +
    theme_memo() + theme(legend.position = "bottom", panel.spacing = unit(16, "pt"), axis.text.x = element_text(size = 7))
  save_fig(p, "N2_users_by_tier", w = 12, h = 5, data = d |> select(f, quarter, tier, users))
}

if (!is.null(overlap) && !is.null(tiers)) {
  cats <- tiers |> distinct(subreddit, category) |> mutate(category = relabel(category))
  both <- overlap |> filter(version == "all", !quarter %in% PARTIAL) |>
    { \(x) bind_rows(x |> transmute(quarter, forum = subreddit_a, other = subreddit_b, jaccard, shared_users),
                     x |> transmute(quarter, forum = subreddit_b, other = subreddit_a, jaccard, shared_users)) }() |>
    mutate(f = tolower(forum)) |> filter(f %in% FORUMS, !tolower(other) %in% EXCLUDE) |> filter(keep_q(f, quarter)) |>
    left_join(cats, by = c("other" = "subreddit"))
  qs <- last_n(both$quarter, 4)
  d <- both |> filter(quarter %in% qs) |> group_by(f, other, category) |>
    summarise(jaccard = mean(jaccard), shared_users = mean(shared_users), .groups = "drop") |>
    group_by(f) |> slice_max(jaccard, n = 15, with_ties = FALSE) |> ungroup() |>
    mutate(forum = factor(FL[f], levels = FL), lab = paste0("r/", other, "___", f))
  p <- ggplot(d, aes(jaccard, reorder(lab, jaccard), fill = category)) + geom_col(width = 0.75) +
    facet_wrap(~forum, scales = "free_y", nrow = 1) + scale_y_discrete(labels = function(x) sub("___.*$", "", x)) +
    scale_x_continuous(labels = label_number(accuracy = 0.01), expand = expansion(mult = c(0, 0.05))) +
    scale_fill_manual(values = CAT_COLS, name = NULL) +
    labs(title = "Which communities share users with each forum",
         subtitle = sprintf("Jaccard similarity: users active in both / users active in either; mean of %s; top 15", period_lab(qs)),
         x = "Jaccard similarity", y = NULL, caption = cap(SOURCE)) +
    theme_memo(10) + theme(legend.position = "bottom", panel.spacing = unit(14, "pt"))
  save_fig(p, "N3_nearest_subreddits", w = 13, h = 6, data = d |> select(forum, other, category, jaccard, shared_users))
  for (f in FORUMS) {
    top <- d |> filter(f == !!f) |> slice_max(jaccard, n = 8) |> pull(other)
    df <- both |> filter(f == !!f, other %in% top) |> mutate(date = q_date(quarter), other = paste0("r/", other))
    if (!nrow(df)) next
    ord <- df |> filter(quarter %in% qs) |> group_by(other) |> summarise(j = mean(jaccard)) |> arrange(-j) |> pull(other)
    df$other <- factor(df$other, levels = ord)
    p <- ggplot(df, aes(date, jaccard, colour = other)) + geom_line(linewidth = 0.9) + geom_point(size = 1) +
      x_quarters(df$date) + scale_y_continuous(limits = c(0, NA)) +
      scale_colour_manual(values = setNames(LINE8[seq_along(ord)], ord), name = NULL) +
      labs(title = sprintf("%s: how user overlap with its closest communities changed", FL[f]),
           subtitle = "Jaccard similarity of active users by quarter: the 8 subreddits closest in the latest four quarters",
           x = NULL, y = "Jaccard similarity", caption = cap(SOURCE)) + theme_memo()
    save_fig(p, paste0("N3b_overlap_over_time_", f), w = 10, h = 5.5, data = df |> select(quarter, other, category, jaccard, shared_users))
  }
}

if (!is.null(copart)) {
  d <- copart |> mutate(f = tolower(subreddit)) |> filter(keep_q(f, quarter)) |>
    mutate(forum = factor(FL[f], levels = FL), date = q_date(quarter))
  p <- ggplot(d, aes(date, comments_in_capped_threads_share, colour = forum)) + geom_line(linewidth = 0.9) + geom_point(size = 1.2) +
    x_quarters(d$date) + scale_y_continuous(labels = percent, limits = c(0, NA)) + scale_colour_manual(values = FORUM_COLS, name = NULL) +
    labs(title = "Methods note: comments left out of the thread co-participation networks",
         subtitle = "Share of each forum's comments in threads with 500+ regulars commenting, which are too large to include",
         x = NULL, y = "Share of comments", caption = cap(SOURCE)) + theme_memo() + theme(legend.position = "top")
  save_fig(p, "N4_comments_in_threads_left_out", w = 10, h = 4.8, data = d |> select(forum, quarter, threads_capped, comments_in_capped_threads_share))
}

if (!is.null(pdist)) {
  bins <- c("1", "2", "3-4", "5-9", "10-19", "20-49", "50-99", "100-199", "200-499", "500+")
  for (f in FORUMS) {
    qs <- last_n(pdist$quarter[tolower(pdist$forum) == f], 1)
    df <- pdist |> filter(tolower(forum) == f, quarter %in% qs) |>
      pivot_longer(c(users_share, items_share), names_to = "measure") |>
      mutate(measure = factor(recode(measure, users_share = "Share of users", items_share = "Share of posts and comments"),
                              levels = c("Share of users", "Share of posts and comments")),
             bin = factor(bin, levels = bins))
    if (!nrow(df)) next
    p <- ggplot(df, aes(bin, value, fill = measure)) + geom_col(position = position_dodge(width = 0.8), width = 0.75) +
      scale_y_continuous(labels = percent, expand = expansion(mult = c(0, 0.05))) +
      scale_fill_manual(values = c("Share of users" = "#BBBBBB", "Share of posts and comments" = unname(FORUM_COLS[FL[f]])), name = NULL) +
      labs(title = sprintf("%s: how much each participant writes", FL[f]),
           subtitle = sprintf("Users by number of posts and comments in the forum, and their share of all posts and comments, %s", qs),
           x = "Posts and comments in the quarter", y = NULL, caption = cap(SOURCE)) +
      theme_memo() + theme(legend.position = "top")
    save_fig(p, paste0("P1_participation_", f), w = 9.5, h = 5, data = df)
  }
}

# =============================================================== M: newcomers
if (!is.null(origins)) {
  d <- origins |> mutate(f = tolower(forum), quarter = q_of_month(cohort_month), community_type = relabel(community_type)) |>
    filter(keep_q(f, quarter))
  base <- d |> distinct(f, cohort_month, quarter, newcomers) |> group_by(f, quarter) |> summarise(newcomers = sum(newcomers), .groups = "drop")
  d <- d |> group_by(f, quarter, community_type) |> summarise(users = sum(users, na.rm = TRUE), .groups = "drop") |>
    left_join(base, by = c("f", "quarter")) |> mutate(share = users / newcomers, date = q_date(quarter)) |>
    filter(newcomers >= 200, community_type %in% names(GROUP_COLS)) |>
    mutate(community_type = factor(community_type, levels = names(GROUP_COLS)))
  for (f in FORUMS) {
    df <- d |> filter(f == !!f)
    if (!nrow(df)) next
    p <- ggplot(df, aes(date, share, colour = community_type)) + geom_line(linewidth = 1) + geom_point(size = 1.3) +
      x_quarters(df$date) + scale_y_continuous(labels = percent, limits = c(0, NA)) +
      scale_colour_manual(values = GROUP_COLS, name = NULL, drop = TRUE) +
      labs(title = sprintf("%s: where newcomers were active before they arrived", FL[f]),
           subtitle = "Share of each quarter's newcomers active in each community group in the 6 months before their first post or comment\n(a newcomer can count in several)",
           x = "Quarter of first post or comment in the forum", y = "Share of newcomers",
           caption = cap(SOURCE, "Politics combines general, partisan, ideological and cross-partisan Q&A subreddits.",
                         "'Outside the 150-subreddit sample': no activity in the sample's other subreddits; they may be active elsewhere on Reddit.",
                         "Quarters with fewer than 200 newcomers left out.")) +
      theme_memo() + theme(legend.position = "right")
    save_fig(p, paste0("M1_newcomer_origins_", f), w = 11, h = 5.5, data = df |> select(quarter, community_type, users, newcomers, share))
  }
}

if (!is.null(cohorts)) {
  d <- cohorts |> mutate(f = tolower(forum), quarter = q_of_month(cohort_month)) |> filter(keep_q(f, quarter)) |>
    group_by(f, quarter) |>
    summarise(again3 = weighted.mean(active_again_within_3m, newcomers, na.rm = TRUE),
              reg_later = weighted.mean(regular_in_a_later_quarter, newcomers),
              newcomers = sum(newcomers), min_obs = min(months_observed_after), .groups = "drop") |>
    filter(newcomers >= 200, min_obs >= 3) |> mutate(forum = factor(FL[f], levels = FL), date = q_date(quarter))
  p <- ggplot(d, aes(date, again3, colour = forum)) + geom_line(linewidth = 1) + geom_point(size = 1.5) +
    x_quarters(d$date) + scale_y_continuous(labels = percent, limits = c(0, NA)) + scale_colour_manual(values = FORUM_COLS, name = NULL) +
    labs(title = "Do newcomers come back? Three forums",
         subtitle = "Share of each quarter's newcomers who posted or commented in the forum again within 3 months",
         x = "Quarter of first post or comment in the forum", y = "Share of newcomers", caption = cap(SOURCE)) +
    theme_memo() + theme(legend.position = "top")
  save_fig(p, "M2a_newcomers_back_within_3_months", w = 10, h = 5, data = d |> select(forum, quarter, newcomers, again3))
  p <- ggplot(d, aes(date, reg_later, colour = forum)) + geom_line(linewidth = 1) + geom_point(size = 1.5) +
    x_quarters(d$date) + scale_y_continuous(labels = percent, limits = c(0, NA)) + scale_colour_manual(values = FORUM_COLS, name = NULL) +
    labs(title = "How many newcomers become regulars? Three forums",
         subtitle = "Share of each quarter's newcomers who were later a regular: 5+ posts or comments in a quarter, in at least 2 of its months",
         x = "Quarter of first post or comment in the forum", y = "Share of newcomers",
         caption = cap(SOURCE, "Later newcomers have had less time to become regulars, so recent quarters are lower partly by construction.")) +
    theme_memo() + theme(legend.position = "top")
  save_fig(p, "M2b_newcomers_become_regulars", w = 10, h = 5, data = d |> select(forum, quarter, newcomers, reg_later))
}

if (!is.null(feed)) {
  d <- feed |> mutate(f = tolower(forum)) |> filter(keep_m(f, month), commenters >= 100) |>
    mutate(forum = factor(FL[f], levels = FL), date = m_date(month))
  p <- ggplot(d, aes(date, newcomer_share, colour = forum)) + geom_line(linewidth = 0.9) +
    x_months(d$date) + scale_y_continuous(labels = percent, limits = c(0, NA)) + scale_colour_manual(values = FORUM_COLS, name = NULL) +
    labs(title = "Share of each month's commenters who are new to the forum",
         subtitle = "Commenters whose first post or comment in the forum was that month",
         x = NULL, y = "Share of commenters",
         caption = cap(SOURCE, "r/technology's first months overstate newcomers: the data start in Nov 2021.")) +
    theme_memo() + theme(legend.position = "top")
  save_fig(p, "M3a_new_commenters", w = 10, h = 5, data = d |> select(forum, month, commenters, newcomer_share))
  cut <- seq(max(d$date), by = "-5 months", length.out = 2)[2]            # the last 6 months
  p <- ggplot(d, aes(date, driveby_share, colour = forum)) +
    annotate("rect", xmin = cut, xmax = max(d$date), ymin = -Inf, ymax = Inf, fill = "grey92") +
    annotate("text", x = cut, y = Inf, label = " too soon to tell", hjust = 0, vjust = 1.5, size = 3, colour = "grey40") +
    geom_line(linewidth = 0.9) + x_months(d$date) + scale_y_continuous(labels = percent, limits = c(0, NA)) +
    scale_colour_manual(values = FORUM_COLS, name = NULL) +
    labs(title = "Share of each month's commenters who post once and never return",
         subtitle = "Commenters whose single post or comment in the forum, across Nov 2021-Oct 2026, was that month",
         x = NULL, y = "Share of commenters",
         caption = cap(SOURCE, "Shaded: the last 6 months, where people have had little time to return, so the share is overstated.")) +
    theme_memo() + theme(legend.position = "top")
  save_fig(p, "M3b_single_item_commenters", w = 10, h = 5, data = d |> select(forum, month, commenters, driveby_share))
}

if (!is.null(ttier)) {
  d <- ttier |> mutate(f = tolower(forum)) |> filter(keep_q(f, quarter), comments >= 100) |>
    mutate(forum = factor(FL[f], levels = FL), date = q_date(quarter), tier = factor(tier, levels = names(TIER_COLS)))
  p <- ggplot(d, aes(date, top1_share, colour = tier)) + geom_line(linewidth = 1) + geom_point(size = 1.2) +
    facet_wrap(~forum, nrow = 1, scales = "free_x") + x_quarters(d$date) +
    scale_y_continuous(labels = percent, limits = c(0, NA)) + scale_colour_manual(values = TIER_COLS, labels = TIER_LAB, name = NULL) +
    labs(title = "Do occasional participants gather in the most popular threads?",
         subtitle = "Share of each group's comments made in the month's top 1% of threads (by number of comments)",
         x = NULL, y = "Share of the group's comments", caption = cap(SOURCE)) +
    theme_memo() + theme(legend.position = "bottom", panel.spacing = unit(16, "pt"), axis.text.x = element_text(size = 7))
  save_fig(p, "M3c_popular_threads_by_tier", w = 12, h = 5, data = d |> select(forum, quarter, tier, comments, top1_share))
}

if (!is.null(rorig)) {
  since_levels <- c("This quarter", "1 quarter ago", paste(2:7, "quarters ago"), "8+ quarters ago")
  for (f in FORUMS) {
    qs <- last_n(rorig$quarter[tolower(rorig$forum) == f], 1)
    df <- rorig |> filter(tolower(forum) == f, quarter %in% qs, !is.na(regulars)) |>
      mutate(since = pmin(quarters_since_first, 8), first_tier = factor(first_tier, levels = names(TIER_COLS))) |>
      group_by(since, first_tier) |> summarise(regulars = sum(regulars), .groups = "drop") |>
      mutate(share = regulars / sum(regulars),
             since_lab = factor(case_when(since == 0 ~ "This quarter", since == 1 ~ "1 quarter ago",
                                          since == 8 ~ "8+ quarters ago", TRUE ~ paste(since, "quarters ago")), levels = since_levels))
    if (!nrow(df)) next
    p <- ggplot(df, aes(since_lab, share, fill = first_tier)) + geom_col(width = 0.75) +
      scale_y_continuous(labels = percent, expand = expansion(mult = c(0, 0.05))) +
      scale_fill_manual(values = TIER_COLS, labels = TIER_LAB, name = "How active they were in their first quarter", drop = FALSE) +
      labs(title = sprintf("%s: how today's regulars started", FL[f]),
           subtitle = sprintf("Regulars in %s, by when they first posted or commented in the forum and how active they were then", qs),
           x = "First post or comment in the forum", y = "Share of regulars",
           caption = cap(SOURCE, "Regular: 5+ posts or comments in the quarter, in at least 2 of its months.",
                         if (f == "technology") "r/technology: users active since the data start (Nov 2021) may have started earlier." else "")) +
      theme_memo() + theme(legend.position = "bottom") + guides(fill = guide_legend(ncol = 1))
    save_fig(p, paste0("M9_regulars_how_they_started_", f), w = 10, h = 5.8, data = df |> select(since_lab, first_tier, regulars, share))
  }
}

# =============================================================== M: where else participants are active
if (!is.null(cgroups)) {
  cg <- cgroups |> mutate(f = tolower(forum), community_group = relabel(community_group)) |> filter(keep_q(f, quarter))
  shares <- function(x) x |> group_by(f, forum_tier, community_group) |>
    summarise(users = sum(users, na.rm = TRUE), forum_users = sum(forum_users), .groups = "drop") |>
    mutate(share = users / forum_users)
  levs <- c("(any other subreddit)", SIX, "AskReddit")
  qs <- last_n(cg$quarter, 2)
  d <- shares(cg |> filter(quarter %in% qs)) |> filter(community_group %in% levs) |>
    mutate(forum = factor(FL[f], levels = FL), community_group = factor(community_group, levels = rev(levs)),
           forum_tier = factor(forum_tier, levels = names(TIER_COLS)))
  p <- ggplot(d, aes(share, community_group, fill = forum_tier)) + geom_col(position = position_dodge2(reverse = TRUE), width = 0.75) +
    facet_wrap(~forum, nrow = 1) + scale_x_continuous(labels = percent, expand = expansion(mult = c(0, 0.05))) +
    scale_fill_manual(values = TIER_COLS, labels = TIER_LAB, name = "Tier in the forum") +
    labs(title = "Overview: where else each forum's participants are active, the same quarter",
         subtitle = sprintf("Share of the forum's users also active in each community group, %s", period_lab(qs)),
         x = "Share of the forum's users", y = NULL, caption = cap(SOURCE, "Politics combines the four political types.")) +
    theme_memo(10) + theme(legend.position = "bottom", panel.spacing = unit(16, "pt")) + guides(fill = guide_legend(ncol = 1))
  save_fig(p, "M4_concurrent_overview", w = 12, h = 6, data = d)
  for (f in FORUMS) {
    qf <- sort(unique(cg$quarter[cg$f == f]))
    if (length(qf) < 2) next
    early <- head(qf, 2); late <- tail(qf, 2)
    df <- bind_rows(shares(cg |> filter(f == !!f, quarter %in% early)) |> mutate(period = paste("First quarters:", period_lab(early))),
                    shares(cg |> filter(f == !!f, quarter %in% late)) |> mutate(period = paste("Latest quarters:", period_lab(late)))) |>
      filter(community_group %in% levs) |>
      mutate(community_group = factor(community_group, levels = rev(levs)), forum_tier = factor(forum_tier, levels = names(TIER_COLS)),
             period = factor(period, levels = unique(period)))
    p <- ggplot(df, aes(share, community_group, fill = forum_tier)) + geom_col(position = position_dodge2(reverse = TRUE), width = 0.75) +
      facet_wrap(~period, nrow = 1) + scale_x_continuous(labels = percent, expand = expansion(mult = c(0, 0.05))) +
      scale_fill_manual(values = TIER_COLS, labels = TIER_LAB, name = "Tier in the forum") +
      labs(title = sprintf("%s: where else participants are active, then and now", FL[f]),
           subtitle = "Share of the forum's users also active in each community group the same quarter",
           x = "Share of the forum's users", y = NULL,
           caption = cap(SOURCE, "Politics combines the four political types. Large communities (AskReddit, r/technology) overlap with many users partly because of their size; see the lift figure (M4b).")) +
      theme_memo(10) + theme(legend.position = "bottom", panel.spacing = unit(16, "pt")) + guides(fill = guide_legend(ncol = 1))
    save_fig(p, paste0("M4_concurrent_then_now_", f), w = 11, h = 6, data = df)
    dt <- cg |> filter(f == !!f, community_group %in% SIX) |> group_by(quarter, community_group) |>
      summarise(users = sum(users, na.rm = TRUE), users_ai = sum(users_ai, na.rm = TRUE), forum_users = sum(forum_users), .groups = "drop") |>
      mutate(any = users / forum_users, ai = users_ai / forum_users, date = q_date(quarter),
             community_group = factor(community_group, levels = SIX))
    for (v in list(list(col = "any", name = "M5_concurrent_over_time_", sub = "Share of the forum's users active in each community group the same quarter (any posts or comments there)"),
                   list(col = "ai", name = "M5b_concurrent_ai_matched_", sub = "Share of the forum's users who posted or commented about AI (AI-matched) in each community group the same quarter"))) {
      p <- ggplot(dt, aes(date, .data[[v$col]], colour = community_group)) + geom_line(linewidth = 1) + geom_point(size = 1.2) +
        x_quarters(dt$date) + scale_y_continuous(labels = percent, limits = c(0, NA)) +
        scale_colour_manual(values = GROUP_COLS, name = NULL) +
        labs(title = sprintf("%s: where else participants are active, over time", FL[f]), subtitle = v$sub,
             x = NULL, y = "Share of the forum's users", caption = cap(SOURCE, "Politics combines the four political types.")) +
        theme_memo() + theme(legend.position = "right")
      save_fig(p, paste0(v$name, f), w = 10.5, h = 5.2, data = dt |> select(quarter, community_group, users, users_ai, forum_users, any, ai))
    }
  }
}

if (!is.null(conc_sub) && !is.null(tiers) && !is.null(breadth)) {
  allusers <- breadth |> group_by(quarter) |> summarise(all_users = sum(users))
  subusers <- tiers |> group_by(subreddit, category, quarter) |> summarise(sub_users = sum(users), .groups = "drop")
  for (f in FORUMS) {
    qs <- last_n(conc_sub$quarter[tolower(conc_sub$forum) == f], 2)
    fu <- tiers |> filter(tolower(subreddit) == f, quarter %in% qs) |> group_by(quarter) |> summarise(forum_users = sum(users))
    df <- conc_sub |> filter(tolower(forum) == f, quarter %in% qs, !tolower(subreddit) %in% c(EXCLUDE, f)) |>
      group_by(quarter, subreddit) |> summarise(both = sum(users, na.rm = TRUE), .groups = "drop") |>
      left_join(fu, by = "quarter") |> left_join(subusers, by = c("subreddit", "quarter")) |> left_join(allusers, by = "quarter") |>
      group_by(subreddit, category) |>
      summarise(both = sum(both), forum_users = sum(forum_users), sub_users = sum(sub_users), all_users = sum(all_users), .groups = "drop") |>
      mutate(share_forum = both / forum_users, share_all = sub_users / all_users, lift = share_forum / share_all,
             category = relabel(category)) |>
      filter(both >= 50) |> slice_max(lift, n = 15, with_ties = FALSE)
    if (!nrow(df)) next
    p <- ggplot(df, aes(lift, reorder(paste0("r/", subreddit), lift), fill = category)) + geom_col(width = 0.75) +
      geom_vline(xintercept = 1, linetype = "22", colour = "grey40") +
      geom_text(aes(label = paste0(percent(share_forum, 0.1), " of users")), hjust = -0.08, size = 2.8, colour = "grey30") +
      scale_x_continuous(expand = expansion(mult = c(0, 0.2))) + scale_fill_manual(values = CAT_COLS, name = NULL) +
      labs(title = sprintf("%s: the communities its users over-represent", FL[f]),
           subtitle = sprintf("Lift = share of the forum's users active there / share of all sample users active there, %s\n(1 = no more than expected; size alone does not raise lift)", period_lab(qs)),
           x = "Lift", y = NULL,
           caption = cap(SOURCE, "Subreddits with at least 50 users in common. Labels: share of the forum's users also active there.")) +
      theme_memo(10) + theme(legend.position = "bottom")
    save_fig(p, paste0("M4b_lift_", f), w = 10, h = 6.5, data = df)
  }
}

if (!is.null(carried) && !is.null(tiers)) {
  regs <- tiers |> filter(tier == "regular") |> select(subreddit, quarter, regulars = users)
  for (f in FORUMS) {
    d <- carried |> filter(tolower(forum) == f, !tolower(home_subreddit) %in% EXCLUDE) |> filter(keep_q(f, quarter)) |>
      left_join(regs, by = c("home_subreddit" = "subreddit", "quarter")) |>
      mutate(share = users / regulars, date = q_date(quarter), home_category = relabel(home_category))
    if (!nrow(d)) next
    top <- d |> filter(quarter %in% last_n(d$quarter, 2), regulars >= 200) |> group_by(home_subreddit) |>
      summarise(s = mean(share, na.rm = TRUE)) |> slice_max(s, n = 8) |> pull(home_subreddit)
    if (!length(top)) next
    df <- d |> filter(home_subreddit %in% top) |> mutate(home_subreddit = factor(paste0("r/", home_subreddit), levels = paste0("r/", top)))
    p <- ggplot(df, aes(date, share, colour = home_subreddit)) + geom_line(linewidth = 1) + geom_point(size = 1.2) +
      x_quarters(df$date) + scale_y_continuous(labels = percent, limits = c(0, NA)) +
      scale_colour_manual(values = setNames(LINE8[seq_along(top)], paste0("r/", top)), name = NULL) +
      labs(title = sprintf("Regulars elsewhere who drop into %s", FL[f]),
           subtitle = sprintf("Share of each subreddit's regulars who were one-off or occasional in %s the same quarter (the 8 highest recently)", FL[f]),
           x = NULL, y = "Share of the subreddit's regulars",
           caption = cap(SOURCE, "Subreddits with 200+ regulars. Dividing by the subreddit's regulars removes the effect of its size.")) +
      theme_memo() + theme(legend.position = "right")
    save_fig(p, paste0("M6_regulars_dropping_in_", f), w = 10.5, h = 5.2, data = df |> select(quarter, home_subreddit, home_category, users, regulars, share))
  }
}

if (!is.null(ftier)) {
  for (f in FORUMS) {
    qs <- last_n(ftier$quarter[tolower(ftier$forum) == f], 2)
    d <- ftier |> filter(tolower(forum) == f, quarter %in% qs) |> group_by(flair, tier) |>
      summarise(Comments = sum(comments), Posts = sum(posts, na.rm = TRUE), Users = sum(users, na.rm = TRUE), .groups = "drop") |>
      pivot_longer(c(Comments, Posts, Users), names_to = "measure") |>
      group_by(measure, tier) |> mutate(share = value / sum(value)) |> ungroup()
    if (!nrow(d)) next
    ord <- d |> filter(measure == "Comments") |> group_by(flair) |> summarise(s = sum(value)) |> arrange(s) |> pull(flair)
    d <- d |> mutate(flair = factor(flair, levels = unique(c(setdiff(unique(d$flair), ord), ord))),
                     tier = factor(tier, levels = names(TIER_COLS)),
                     measure = factor(measure, levels = c("Comments", "Posts", "Users")))
    p <- ggplot(d, aes(share, flair, fill = tier)) + geom_col(position = position_dodge2(width = 0.85, reverse = TRUE, padding = 0.05), width = 0.8) +
      facet_wrap(~measure, nrow = 1) + scale_x_continuous(labels = percent, expand = expansion(mult = c(0, 0.05))) +
      scale_fill_manual(values = TIER_COLS, labels = TIER_LAB, name = NULL) +
      labs(title = sprintf("%s: which threads each tier takes part in", FL[f]),
           subtitle = sprintf("Share of each tier's comments, posts and users by post flair, %s", period_lab(qs)),
           x = NULL, y = "Post flair", caption = cap(SOURCE, "Users: a user counts once for each flair they commented under.")) +
      theme_memo(10) + theme(legend.position = "bottom", panel.spacing = unit(16, "pt")) + guides(fill = guide_legend(ncol = 1))
    save_fig(p, paste0("M7_flairs_by_tier_", f), w = 13, h = 7, data = d)
  }
}

# =============================================================== M: concentration and crossposts
if (!is.null(conc)) {
  comp_cols <- c(FORUM_COLS, "r/ChatGPT" = "#999999", "r/aiwars" = "#44AA99", "r/singularity" = "#AA4499",
                 "r/AskReddit" = "#222222", "r/politics" = "#1F4E79", "r/Conservative" = "#CC3311", "r/democrats" = "#6699CC",
                 "r/PoliticalDiscussion" = "#117733")
  d <- conc |> filter(month >= "2021-12", month < "2026-10", users >= 100) |>
    mutate(sub = paste0("r/", subreddit), f = tolower(subreddit)) |>
    filter(!(f %in% FORUMS) | keep_m(f, month)) |>
    mutate(date = m_date(month), forum = sub %in% names(FORUM_COLS),
           sub = factor(sub, levels = intersect(names(comp_cols), unique(sub))))
  for (v in list(list(col = "gini", name = "M8a_gini", title = "How unequal is participation? Gini coefficient by month",
                      sub = "Inequality of posts and comments across a subreddit's users that month: 0 = everyone posts the same amount; 1 = one person writes everything"),
                 list(col = "top10_share", name = "M8b_top10_share", title = "Share of posts and comments written by the most active 10% of users",
                      sub = "By subreddit and month"))) {
    p <- ggplot(d, aes(date, .data[[v$col]], colour = sub, linewidth = forum)) + geom_line() +
      x_months(d$date) + scale_y_continuous(limits = c(0, 1), labels = if (v$col == "gini") label_number(0.01) else percent) +
      scale_colour_manual(values = comp_cols, name = NULL) + scale_linewidth_manual(values = c(`TRUE` = 1.1, `FALSE` = 0.5), guide = "none") +
      labs(title = v$title, subtitle = v$sub, x = NULL, y = NULL,
           caption = cap(SOURCE, "Thick lines: the three forums; thin lines: comparison subreddits. Months with fewer than 100 users left out.")) +
      theme_memo() + theme(legend.position = "right")
    save_fig(p, v$name, w = 11, h = 5.5, data = d |> select(subreddit, month, users, items, gini, top10_share))
  }
}

if (!is.null(xposts)) {
  for (f in FORUMS) {
    d <- xposts |> filter(tolower(forum) == f, direction == "into") |> filter(keep_q(f, quarter))
    if (!nrow(d)) next
    top <- d |> group_by(other_subreddit) |> summarise(n = sum(crossposts)) |> slice_max(n, n = 6) |> pull(other_subreddit)
    df <- d |> mutate(source = case_when(!other_subreddit %in% top ~ "Other subreddits in the sample",
                                         grepl("^\\(", other_subreddit) ~ "Outside the sample",
                                         TRUE ~ paste0("r/", other_subreddit))) |>
      group_by(quarter, source) |> summarise(crossposts = sum(crossposts), .groups = "drop") |> mutate(date = q_date(quarter))
    named <- setdiff(unique(df$source), c("Outside the sample", "Other subreddits in the sample"))
    src_cols <- c("Outside the sample" = "#BBBBBB", setNames(LINE8[seq_along(named)], named), "Other subreddits in the sample" = "#777777")
    df$source <- factor(df$source, levels = names(src_cols))
    p <- ggplot(df, aes(date, crossposts, fill = source)) + geom_col(width = 80) + x_quarters(df$date) +
      scale_y_continuous(labels = label_comma(), expand = expansion(mult = c(0, 0.05))) +
      scale_fill_manual(values = src_cols, name = "Source", drop = TRUE) +
      labs(title = sprintf("Crossposts into %s, by quarter and source", FL[f]),
           subtitle = "Posts shared into the forum from another subreddit", x = NULL, y = "Crossposts",
           caption = cap(SOURCE, "'Outside the sample': the original post is in a subreddit outside the 150, so its source is not named here.")) +
      theme_memo() + theme(legend.position = "right")
    save_fig(p, paste0("M10_crossposts_in_", f), w = 10, h = 5, data = df |> select(-date))
  }
}

cat(length(made), "figures in", out, "\n")
