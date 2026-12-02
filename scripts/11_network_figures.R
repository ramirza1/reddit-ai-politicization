# =============================================================================
# 11 - Figures for the public opinion paper, from 03_networks.py and 08_migration.py
#
#   source("scripts/11_network_figures.R")              # in RStudio, from the .Rproj
#   Rscript scripts/11_network_figures.R --config config/paths.yaml
#
# Reads only the aggregate tables in outputs/networks/ and outputs/migration/ (no IDs). Each figure is saved as
# PNG and PDF with the table behind it (<name>_data.csv) in outputs/figures/networks/<run id>/.
# The window's partial quarters (2021Q4: Nov-Dec; 2026Q4: Oct only) are left out of quarterly figures.
# Cells that 08 blanked (fewer than 10 users) count as 0 in sums, so sums over small cells are slight undercounts.
#
#   N1  share of each forum's comments by one-off, occasional and regular participants, by quarter
#   N2  users in each tier, by quarter
#   N3  the subreddits whose users overlap most with each forum's (Jaccard), last 4 full quarters
#   N4  thread co-participation: regulars' share of comments and comments in capped megathreads
#   M1  where each quarter's newcomers were active in the 6 months before, by community type
#   M2  retention of newcomers: active again within 3 months; regular in a later quarter
#   M3  feed signatures by month: newcomer share, drive-by share, comments in the top 1% of threads
#   M4  concurrent participation: share of forum users active in each community type, by forum tier
#   M5  concurrent participation over time, all tiers
#   M6  "carried in": home subreddits of regulars elsewhere who are one-off or occasional in r/antiai
#   M7  their comments by post flair, against all r/antiai commenters
#   M8  concentration: share of items by the top 10% of users, and Gini, by month
#   M9  newcomers' next quarter, by first tier
#   M10 crossposts into each forum, by source subreddit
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
FORUM_LAB <- c(antiai = "r/antiai", technology = "r/technology", accelerate = "r/accelerate")
FORUM_COLS <- c("r/antiai" = "#882255", "r/technology" = "#4477AA", "r/accelerate" = "#DDAA33",
                "r/ChatGPT" = "#999999", "r/aiwars" = "#44AA99")
TIER_COLS <- c("one-off" = "#C8C8C8", "occasional" = "#88CCEE", "regular" = "#1F4E79")
CAT_COLS <- c("AI communities" = "#882255", "AI/ML technical" = "#AA4466", "Tech" = "#CC6677",
              "Work and creative" = "#DDAA33", "Environment" = "#44AA99", "Mental health" = "#AA4499",
              "Politics: ideological" = "#117733", "Cross-partisan Q&A" = "#88CCEE",
              "Politics: general" = "#1F4E79", "Politics: partisan" = "#4477AA", "State and local" = "#E07B39",
              "General (comparator)" = "#444444", "none in the sample" = "#BBBBBB")
SOURCE <- "Source: Reddit (Arctic Shift archive), 150 subreddits, Nov 2021-Oct 2026; pseudonymous user tables, aggregates only."
PARTIAL <- c("2021Q4", "2026Q4")
EXCLUDE <- c("mentalhealth")

theme_memo <- function(base = 11) {
  theme_minimal(base_size = base) +
    theme(plot.title = element_text(face = "bold", size = base + 1.5),
          plot.subtitle = element_text(colour = "grey30"),
          plot.caption = element_text(colour = "grey45", size = base - 3, hjust = 0),
          plot.title.position = "plot", plot.caption.position = "plot",
          axis.line = element_line(colour = "black", linewidth = 0.4),
          axis.ticks = element_line(colour = "black", linewidth = 0.4),
          axis.text = element_text(colour = "grey15"),
          panel.grid = element_blank(), legend.position = "right",
          strip.text = element_text(face = "bold", hjust = 0),
          plot.margin = margin(6, 24, 6, 6))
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
q_date <- function(q) as.Date(paste0(substr(q, 1, 4), "-", sprintf("%02d", (as.integer(substr(q, 6, 6)) - 1) * 3 + 1), "-01"))
m_date <- function(m) as.Date(paste0(m, "-01"))
flab <- function(x) { y <- FORUM_LAB[tolower(x)]; ifelse(is.na(y), paste0("r/", x), y) }
x_time <- function() scale_x_date(date_breaks = "1 year", date_labels = "%Y", expand = expansion(mult = 0.02))
last4 <- function(qs) tail(sort(setdiff(unique(qs), PARTIAL)), 4)

tiers <- read_if(net_dir, "tiers_summary.csv")
overlap <- read_if(net_dir, "subreddit_overlap.csv")
copart <- read_if(net_dir, "coparticipation_summary.csv")
origins <- read_if(mig_dir, "cohort_origins.csv")
cohorts <- read_if(mig_dir, "cohorts.csv")
feed <- read_if(mig_dir, "feed_signatures.csv")
ctypes <- read_if(mig_dir, "concurrent_types.csv")
carried <- read_if(mig_dir, "carried_in.csv")
cthreads <- read_if(mig_dir, "carried_in_threads.csv")
conc <- read_if(mig_dir, "concentration.csv")
trans <- read_if(mig_dir, "tier_transitions.csv")
xposts <- read_if(mig_dir, "crossposts.csv")
cat("Figures to", out, "\n")

# ---- N1, N2: tiers
if (!is.null(tiers)) {
  d <- tiers |> filter(tolower(subreddit) %in% FORUMS, !quarter %in% PARTIAL, users > 0 | comments > 0) |>
    mutate(forum = factor(flab(subreddit), levels = FORUM_LAB), date = q_date(quarter),
           tier = factor(tier, levels = names(TIER_COLS)))
  p <- ggplot(d, aes(date, comments_share, fill = tier)) +
    geom_area(position = "stack", colour = "white", linewidth = 0.2) +
    facet_wrap(~forum, nrow = 1) + x_time() +
    scale_y_continuous(labels = percent, expand = c(0, 0)) + scale_fill_manual(values = TIER_COLS, name = NULL) +
    labs(title = "Who writes each forum's comments", x = NULL, y = "Share of comments",
         subtitle = "By participants' activity in the forum that quarter: one-off 1 item; occasional 2-4; regular 5+ in 2+ months",
         caption = SOURCE) + theme_memo() + theme(legend.position = "top", panel.spacing = unit(16, "pt"))
  save_fig(p, "N1_comment_share_by_tier", w = 11, h = 4.8, data = d |> select(forum, quarter, tier, comments, comments_share))
  p <- ggplot(d, aes(date, users, colour = tier)) + geom_line(linewidth = 0.9) +
    facet_wrap(~forum, nrow = 1, scales = "free_y") + x_time() +
    scale_y_continuous(labels = label_comma()) + scale_colour_manual(values = TIER_COLS, name = NULL) +
    labs(title = "Participants by tier", subtitle = "Users per quarter (scales differ by forum)", x = NULL, y = "Users",
         caption = SOURCE) + theme_memo() + theme(legend.position = "top", panel.spacing = unit(16, "pt"))
  save_fig(p, "N2_users_by_tier", w = 11, h = 4.8, data = d |> select(forum, quarter, tier, users))
}

# ---- N3: nearest subreddits by user overlap
if (!is.null(overlap) && !is.null(tiers)) {
  cats <- tiers |> distinct(subreddit, category)
  qs <- last4(overlap$quarter)
  d <- overlap |> filter(version == "all", quarter %in% qs) |>
    { \(x) bind_rows(x |> transmute(quarter, forum = subreddit_a, other = subreddit_b, jaccard, shared_users),
                     x |> transmute(quarter, forum = subreddit_b, other = subreddit_a, jaccard, shared_users)) }() |>
    filter(tolower(forum) %in% FORUMS, !tolower(other) %in% EXCLUDE) |>
    group_by(forum, other) |> summarise(jaccard = mean(jaccard), shared_users = mean(shared_users), .groups = "drop") |>
    left_join(cats, by = c("other" = "subreddit")) |>
    group_by(forum) |> slice_max(jaccard, n = 15, with_ties = FALSE) |> ungroup() |>
    mutate(forum = factor(flab(forum), levels = FORUM_LAB),
           lab = paste0("r/", other, "___", forum))
  p <- ggplot(d, aes(jaccard, reorder(lab, jaccard), fill = category)) + geom_col(width = 0.75) +
    facet_wrap(~forum, scales = "free_y", nrow = 1) +
    scale_y_discrete(labels = function(x) sub("___.*$", "", x)) +
    scale_x_continuous(labels = label_number(accuracy = 0.01), expand = expansion(mult = c(0, 0.05))) +
    scale_fill_manual(values = CAT_COLS, name = NULL) +
    labs(title = "Which communities share users with each forum",
         subtitle = sprintf("Jaccard similarity of active users (shared / in either), mean of %s to %s; top 15", qs[1], tail(qs, 1)),
         x = "Jaccard similarity", y = NULL, caption = SOURCE) +
    theme_memo(10) + theme(legend.position = "bottom", panel.spacing = unit(14, "pt"))
  save_fig(p, "N3_nearest_subreddits", w = 13, h = 6, data = d |> select(forum, other, category, jaccard, shared_users))
}

# ---- N4: co-participation diagnostics
if (!is.null(copart)) {
  d <- copart |> filter(!quarter %in% PARTIAL) |>
    transmute(forum = factor(flab(subreddit), levels = FORUM_LAB), quarter, date = q_date(quarter),
              `Regulars' share of comments` = regular_comment_share,
              `Comments in threads left out (500+ regulars)` = comments_in_capped_threads_share) |>
    pivot_longer(-c(forum, quarter, date), names_to = "measure")
  p <- ggplot(d, aes(date, value, colour = forum)) + geom_line(linewidth = 0.9) +
    facet_wrap(~measure, nrow = 1) + x_time() + scale_y_continuous(labels = percent, limits = c(0, NA)) +
    scale_colour_manual(values = FORUM_COLS, name = NULL) +
    labs(title = "Thread co-participation networks: what they cover", x = NULL, y = NULL,
         subtitle = "Networks link regulars who comment in the same threads; the largest threads are left out",
         caption = SOURCE) + theme_memo() + theme(legend.position = "top", panel.spacing = unit(18, "pt"))
  save_fig(p, "N4_coparticipation_coverage", w = 10, h = 4.6, data = d |> select(-date))
}

# ---- M1: newcomer origins, by quarter of first activity
if (!is.null(origins)) {
  d <- origins |> mutate(quarter = paste0(substr(cohort_month, 1, 4), "Q", (as.integer(substr(cohort_month, 6, 7)) - 1) %/% 3 + 1)) |>
    filter(!quarter %in% PARTIAL)
  base <- d |> distinct(forum, cohort_month, quarter, newcomers) |> group_by(forum, quarter) |>
    summarise(newcomers = sum(newcomers), .groups = "drop")
  d <- d |> group_by(forum, quarter, community_type) |> summarise(users = sum(users, na.rm = TRUE), .groups = "drop") |>
    left_join(base, by = c("forum", "quarter")) |> mutate(share = users / newcomers) |>
    filter(newcomers >= 200)
  top <- d |> filter(community_type != "none in the sample") |> group_by(community_type) |>
    summarise(s = mean(share)) |> slice_max(s, n = 6) |> pull(community_type)
  d <- d |> filter(community_type %in% c(top, "none in the sample")) |>
    mutate(forum = factor(flab(forum), levels = FORUM_LAB), date = q_date(quarter),
           community_type = factor(community_type, levels = c(top, "none in the sample")))
  p <- ggplot(d, aes(date, share, colour = community_type)) + geom_line(linewidth = 0.9) +
    facet_wrap(~forum, nrow = 1) + x_time() + scale_y_continuous(labels = percent, limits = c(0, NA)) +
    scale_colour_manual(values = CAT_COLS, name = NULL) +
    labs(title = "Where newcomers were active before they arrived",
         subtitle = "Share of each quarter's newcomers active in each community type in the 6 months before (a newcomer can count in several)",
         x = NULL, y = "Share of newcomers",
         caption = paste(SOURCE, "Quarters with fewer than 200 newcomers left out. 'None in the sample' = no activity in the 150 subreddits, not new to Reddit.")) +
    theme_memo() + theme(legend.position = "bottom", panel.spacing = unit(16, "pt"))
  save_fig(p, "M1_newcomer_origins", w = 12, h = 5.2, data = d |> select(forum, quarter, community_type, users, newcomers, share))
}

# ---- M2: retention
if (!is.null(cohorts)) {
  d <- cohorts |> mutate(quarter = paste0(substr(cohort_month, 1, 4), "Q", (as.integer(substr(cohort_month, 6, 7)) - 1) %/% 3 + 1)) |>
    filter(!quarter %in% PARTIAL) |>
    group_by(forum, quarter) |>
    summarise(`Active again within 3 months` = weighted.mean(active_again_within_3m, newcomers, na.rm = TRUE),
              `Regular in a later quarter` = weighted.mean(regular_in_a_later_quarter, newcomers),
              newcomers = sum(newcomers), min_obs = min(months_observed_after), .groups = "drop") |>
    filter(newcomers >= 200, min_obs >= 3) |>
    pivot_longer(c(`Active again within 3 months`, `Regular in a later quarter`), names_to = "measure") |>
    mutate(forum = factor(flab(forum), levels = FORUM_LAB), date = q_date(quarter))
  p <- ggplot(d, aes(date, value, colour = forum)) + geom_line(linewidth = 0.9) + geom_point(size = 1.2) +
    facet_wrap(~measure, nrow = 1, scales = "free_y") + x_time() +
    scale_y_continuous(labels = percent, limits = c(0, NA)) + scale_colour_manual(values = FORUM_COLS, name = NULL) +
    labs(title = "Do newcomers come back?", x = "Quarter of first activity", y = "Share of newcomers",
         subtitle = "Newcomers by the quarter of their first post or comment in the forum",
         caption = paste(SOURCE, "Later cohorts have had less time to become regulars (right-censored).")) +
    theme_memo() + theme(legend.position = "top", panel.spacing = unit(18, "pt"))
  save_fig(p, "M2_retention", w = 10, h = 4.6, data = d |> select(-date))
}

# ---- M3: feed signatures
if (!is.null(feed)) {
  d <- feed |> filter(month >= "2021-12") |>
    transmute(forum = factor(flab(forum), levels = FORUM_LAB), month, date = m_date(month), commenters,
              `Newcomers (first month in forum)` = newcomer_share,
              `Drive-by (one item in 5 years)` = driveby_share,
              `Comments in the top 1% of threads` = top1pct_thread_comment_share) |>
    pivot_longer(-c(forum, month, date, commenters), names_to = "measure") |>
    filter(commenters >= 100) |>
    mutate(measure = factor(measure, levels = c("Newcomers (first month in forum)", "Drive-by (one item in 5 years)",
                                                "Comments in the top 1% of threads")))
  p <- ggplot(d, aes(date, value, colour = forum)) + geom_line(linewidth = 0.7) +
    facet_wrap(~measure, nrow = 1) + x_time() + scale_y_continuous(labels = percent, limits = c(0, NA)) +
    scale_colour_manual(values = FORUM_COLS, name = NULL) +
    labs(title = "Feed signatures", subtitle = "Share of each month's commenters (first two panels) and of comments (third)",
         x = NULL, y = NULL,
         caption = paste(SOURCE, "Months with fewer than 100 commenters left out; the first months of the window overstate newcomers.")) +
    theme_memo() + theme(legend.position = "top", panel.spacing = unit(18, "pt"))
  save_fig(p, "M3_feed_signatures", w = 12, h = 4.6, data = d |> select(-date))
}

# ---- M4, M5: concurrent participation
if (!is.null(ctypes)) {
  qs <- last4(ctypes$quarter)
  d <- ctypes |> filter(quarter %in% qs) |>
    group_by(forum, forum_tier, community_type) |>
    summarise(users = sum(users, na.rm = TRUE), forum_users = sum(forum_users), .groups = "drop") |>
    mutate(share = users / forum_users, forum = factor(flab(forum), levels = FORUM_LAB),
           forum_tier = factor(forum_tier, levels = names(TIER_COLS)))
  keep <- d |> filter(community_type != "(any other subreddit)") |> group_by(community_type) |>
    summarise(s = max(share)) |> slice_max(s, n = 8) |> pull(community_type)
  d4 <- d |> filter(community_type %in% c("(any other subreddit)", keep)) |>
    mutate(community_type = factor(community_type, levels = rev(c("(any other subreddit)", keep))))
  p <- ggplot(d4, aes(share, community_type, fill = forum_tier)) +
    geom_col(position = position_dodge(width = 0.8), width = 0.75) +
    facet_wrap(~forum, nrow = 1) + scale_x_continuous(labels = percent, expand = expansion(mult = c(0, 0.05))) +
    scale_fill_manual(values = TIER_COLS, name = "Tier in the forum", breaks = names(TIER_COLS)) +
    labs(title = "Where else forum participants are active, the same quarter",
         subtitle = sprintf("Share of the forum's users also active in each community type (any activity), %s to %s", qs[1], tail(qs, 1)),
         x = "Share of the forum's users", y = NULL, caption = SOURCE) +
    theme_memo(10) + theme(legend.position = "top", panel.spacing = unit(16, "pt"))
  save_fig(p, "M4_concurrent_by_tier", w = 12, h = 5.5, data = d4 |> select(forum, forum_tier, community_type, users, forum_users, share))

  d <- ctypes |> filter(!quarter %in% PARTIAL, community_type %in% keep) |>
    group_by(forum, quarter, community_type) |>
    summarise(users = sum(users, na.rm = TRUE), users_ai = sum(users_ai, na.rm = TRUE),
              forum_users = sum(forum_users), .groups = "drop") |>
    filter(forum_users >= 500) |>
    mutate(`Any activity` = users / forum_users, `AI-matched activity` = users_ai / forum_users) |>
    pivot_longer(c(`Any activity`, `AI-matched activity`), names_to = "version") |>
    mutate(forum = factor(flab(forum), levels = FORUM_LAB), date = q_date(quarter),
           version = factor(version, levels = c("Any activity", "AI-matched activity")))
  p <- ggplot(d, aes(date, value, colour = community_type, linetype = version)) + geom_line(linewidth = 0.8) +
    facet_wrap(~forum, nrow = 1) + x_time() + scale_y_continuous(labels = percent, limits = c(0, NA)) +
    scale_colour_manual(values = CAT_COLS, name = NULL) + scale_linetype_manual(values = c("solid", "22"), name = NULL) +
    labs(title = "Concurrent participation over time",
         subtitle = "Share of the forum's users active in each community type the same quarter (dashed: with AI-matched posts or comments there)",
         x = NULL, y = "Share of the forum's users", caption = paste(SOURCE, "Quarters with fewer than 500 forum users left out.")) +
    theme_memo() + theme(legend.position = "bottom", panel.spacing = unit(16, "pt"))
  save_fig(p, "M5_concurrent_over_time", w = 12, h = 5.4, data = d |> select(-date))
}

# ---- M6, M7: carried in (r/antiai)
if (!is.null(carried)) {
  qs <- last4(carried$quarter)
  d <- carried |> filter(tolower(forum) == "antiai", quarter %in% qs, !tolower(home_subreddit) %in% EXCLUDE) |>
    group_by(home_subreddit, home_category) |>
    summarise(users = sum(users, na.rm = TRUE), comments = sum(comments_in_forum), .groups = "drop") |>
    slice_max(users, n = 20, with_ties = FALSE)
  if (nrow(d)) {
    p <- ggplot(d, aes(users, reorder(paste0("r/", home_subreddit), users), fill = home_category)) + geom_col(width = 0.75) +
      scale_x_continuous(labels = label_comma(), expand = expansion(mult = c(0, 0.05))) +
      scale_fill_manual(values = CAT_COLS, name = NULL) +
      labs(title = "Concerns carried in: regulars elsewhere who drop into r/antiai",
           subtitle = sprintf("Regulars of each subreddit who were one-off or occasional in r/antiai the same quarter, %s to %s (user-quarters)", qs[1], tail(qs, 1)),
           x = "User-quarters", y = NULL, caption = SOURCE) + theme_memo(10) + theme(legend.position = "bottom")
    save_fig(p, "M6_carried_in_home_subreddits", w = 10, h = 6.5, data = d)
  }
}
if (!is.null(cthreads)) {
  qs <- last4(cthreads$quarter)
  d <- cthreads |> filter(tolower(forum) == "antiai", quarter %in% qs) |>
    group_by(group, flair) |> summarise(comments = sum(comments), .groups = "drop") |>
    group_by(group) |> mutate(share = comments / sum(comments)) |> ungroup()
  groups <- d |> group_by(group) |> summarise(n = sum(comments)) |>
    filter(group %in% c("all commenters", "carried in: any") | n >= 500) |> pull(group)
  d <- d |> filter(group %in% groups)
  ord <- d |> filter(group == "all commenters") |> arrange(share) |> pull(flair)
  d <- d |> mutate(flair = factor(flair, levels = unique(c(setdiff(unique(d$flair), ord), ord))),
                   group = factor(group, levels = c("all commenters", "carried in: any", setdiff(groups, c("all commenters", "carried in: any")))))
  other <- setdiff(levels(d$group), c("all commenters", "carried in: any"))
  oc <- CAT_COLS[sub("^carried in: ", "", other)]; oc[is.na(oc)] <- "#999999"
  gcols <- c("all commenters" = "#222222", "carried in: any" = "#BBBBBB", setNames(oc, other))
  p <- ggplot(d, aes(share, flair, fill = group)) +
    geom_col(position = position_dodge2(width = 0.85, reverse = TRUE, padding = 0.05), width = 0.8) +
    scale_x_continuous(labels = percent, expand = expansion(mult = c(0, 0.05))) +
    scale_fill_manual(values = gcols, name = NULL) +
    labs(title = "Which r/antiai threads drop-in regulars comment in",
         subtitle = sprintf("Share of comments by post flair, %s to %s; carried in = regular elsewhere, one-off or occasional in r/antiai", qs[1], tail(qs, 1)),
         x = "Share of the group's comments", y = NULL, caption = SOURCE) +
    theme_memo(10) + theme(legend.position = "bottom") + guides(fill = guide_legend(nrow = 2))
  save_fig(p, "M7_carried_in_flairs", w = 10, h = 7, data = d)
}

# ---- M8: concentration
if (!is.null(conc)) {
  d <- conc |> filter(month >= "2021-12", users >= 100) |>
    transmute(subreddit = flab(subreddit), month, date = m_date(month), `Share of items by the top 10% of users` = top10_share,
              `Gini coefficient` = gini) |>
    pivot_longer(-c(subreddit, month, date), names_to = "measure")
  p <- ggplot(d, aes(date, value, colour = subreddit)) + geom_line(linewidth = 0.7) +
    facet_wrap(~measure, nrow = 1) + x_time() + scale_y_continuous(limits = c(0, 1)) +
    scale_colour_manual(values = FORUM_COLS, name = NULL) +
    labs(title = "How concentrated is participation?", subtitle = "Posts and comments per user, by month",
         x = NULL, y = NULL, caption = paste(SOURCE, "Months with fewer than 100 users left out.")) +
    theme_memo() + theme(legend.position = "top", panel.spacing = unit(18, "pt"))
  save_fig(p, "M8_concentration", w = 10, h = 4.6, data = d |> select(-date))
}

# ---- M9: tier transitions (who comes back the next quarter)
if (!is.null(trans)) {
  nxt <- c("one-off", "occasional", "regular")
  next_partial <- vapply(PARTIAL, function(q) { i <- (as.integer(substr(q, 1, 4)) * 4 + as.integer(substr(q, 6, 6)) - 2)
    paste0(i %/% 4, "Q", i %% 4 + 1) }, "")
  d <- trans |> filter(!quarter %in% c(PARTIAL, next_partial), next_quarter %in% nxt) |>
    mutate(forum = factor(flab(forum), levels = FORUM_LAB), date = q_date(quarter),
           first_tier = factor(paste("Started", first_tier), levels = paste("Started", names(TIER_COLS))),
           next_quarter = factor(next_quarter, levels = rev(nxt)))
  p <- ggplot(d, aes(date, share, fill = next_quarter)) + geom_col(width = 80) +
    facet_grid(forum ~ first_tier, scales = "free_y") + x_time() +
    scale_y_continuous(labels = percent, expand = expansion(mult = c(0, 0.05))) +
    scale_fill_manual(values = TIER_COLS, name = "Tier the next quarter", breaks = nxt) +
    labs(title = "Do newcomers come back the next quarter, and how active are they?",
         subtitle = "Share of each quarter's newcomers active in the forum the following quarter, by their first and next tier (the rest: not active)",
         x = "Quarter of first activity", y = "Share of newcomers",
         caption = paste(SOURCE, "Scales differ by row. Cells under 10 users are blank and not counted; 2026Q3 left out (2026Q4 has October only).")) +
    theme_memo(10) + theme(legend.position = "top", panel.spacing = unit(12, "pt"))
  save_fig(p, "M9_tier_transitions", w = 12, h = 7, data = d |> select(-date))
}

# ---- M10: crossposts in
if (!is.null(xposts)) {
  d <- xposts |> filter(direction == "into") |> group_by(forum, other_subreddit) |>
    summarise(crossposts = sum(crossposts), .groups = "drop") |>
    group_by(forum) |> slice_max(crossposts, n = 12, with_ties = FALSE) |> ungroup() |>
    mutate(forum = factor(flab(forum), levels = FORUM_LAB),
           lab = paste0(ifelse(grepl("^\\(", other_subreddit), other_subreddit, paste0("r/", other_subreddit)), "___", forum))
  p <- ggplot(d, aes(crossposts, reorder(lab, crossposts))) + geom_col(fill = "#4477AA", width = 0.75) +
    facet_wrap(~forum, scales = "free", nrow = 1) + scale_y_discrete(labels = function(x) sub("___.*$", "", x)) +
    scale_x_continuous(labels = label_comma(), expand = expansion(mult = c(0, 0.05))) +
    labs(title = "Crossposts into each forum, by source", subtitle = "Nov 2021-Oct 2026", x = "Crossposts", y = NULL,
         caption = SOURCE) + theme_memo(10) + theme(panel.spacing = unit(16, "pt"))
  save_fig(p, "M10_crossposts_in", w = 12, h = 4.8, data = d |> select(-lab))
}

cat(length(made), "figures in", out, "\n")
