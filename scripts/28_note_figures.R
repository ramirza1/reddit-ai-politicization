# =============================================================================
# 28 - Figures for the research note (COMM 6220), Study 2: two figures redrawn for side-by-side reading
#
#   source("scripts/28_note_figures.R")                   # in RStudio, from the .Rproj
#   Rscript scripts/28_note_figures.R --config config/paths.yaml
#
#   N1  sociograms, 2 x 3: r/antiai, r/accelerate and r/technology, first and latest full quarter, one colour scheme
#       for all six panels. 13's X6 names different AI subreddits on each forum's graph, so the same colour means
#       different things from one graph to the next; here every panel uses the same home groups:
#         r/antiai or r/accelerate   the other focal AI forum (on r/technology's graph, either)
#         Other AI communities       every other AI subreddit
#         Politics, Tech, Work and creative, Environment, State and local, AskReddit, Other, No other activity
#       Reads 13's inputs: the sociogram samples from 12_mixing.py (work_root/networks/mixing/, pseudonymous).
#       Writes N1_sociograms_data.csv: the home groups of the users drawn, per panel (counts only, no IDs).
#   N2  political participation: the share of r/technology's and r/AskReddit's participants also active in any
#       political subreddit, and in a partisan one, by quarter (all participants and regulars). Redraws 18's
#       comparison.png in the style of the other figures from outputs/political_drift/comparison.csv, without
#       rerunning 18; the 2024 US election quarters are shaded, and the caption gives 18's within-user split.
#   N3  political discussion of AI by type of community: 100% bars of texts about AI in each period, split into
#       overtly political (national politics: politicians, parties, elections), politicized only (policy topics, no
#       national politics) and other, for political subreddits and each non-political category (6 panels), with the
#       political share in the bars and estimated texts about AI per month above them. From
#       27_spillover.R's volume.csv (texts about AI) and shares.csv (shares "either" and "national_politics").
#
#   N4  Reddit's move to a recommendation-driven feed: documented changes 2021-26 (dated below), with the monthly share
#       of r/TheoryOfReddit posts and comments on each issue by quarter, stacked (29_tor_feed_mentions.py), including API discussion.
#   N4b The same for bots, which get a chart of their own.
#       Without 29's output it draws the timeline alone.
#
# Figures go to outputs/figures/note/<run id>/ (PNG and PDF).
# Packages: install.packages(c("ggplot2", "dplyr", "tidyr", "readr", "scales", "yaml", "igraph"))
# =============================================================================

suppressPackageStartupMessages({
  library(ggplot2); library(dplyr); library(tidyr); library(readr); library(scales); library(yaml); library(igraph)
})
source("scripts/home_groups.R")                   # HOME_BASE_COLS, COUNTERPART_COL: the same colours as 10 and 13

args <- commandArgs(trailingOnly = TRUE)
cfg_path <- if ("--config" %in% args) args[match("--config", args) + 1] else "config/paths.yaml"
paths <- yaml::read_yaml(cfg_path)
outputs <- if (is.null(paths$outputs_root)) "outputs" else paths$outputs_root
smp <- file.path(paths$work_root, "networks", "mixing")
out <- file.path(outputs, "figures", "note", format(Sys.time(), "%Y%m%d_%H%M%S"))
dir.create(out, recursive = TRUE, showWarnings = FALSE)
cat("Figures to", out, "\n")

FORUMS <- c("antiai", "accelerate", "technology")      # column order: the two AI forums, then r/technology
PARTIAL <- c("2021Q4", "2026Q4")
SOURCE <- "Source: Reddit (Arctic Shift archive), 150 subreddits, Nov 2021-Oct 2026; pseudonymous user tables, aggregates only."
cap <- function(x) wrap_format(175)(x)

theme_memo <- function(base = 11) {
  theme_minimal(base_size = base) +
    theme(plot.title = element_text(face = "bold", size = base + 1.5), plot.subtitle = element_text(colour = "grey30"),
          plot.caption = element_text(colour = "grey45", size = base - 3, hjust = 0),
          plot.title.position = "plot", plot.caption.position = "plot",
          axis.line = element_line(colour = "black", linewidth = 0.4), axis.ticks = element_line(colour = "black", linewidth = 0.4),
          axis.text = element_text(colour = "grey15"), panel.grid = element_blank(),
          strip.text = element_text(face = "bold", hjust = 0), plot.margin = margin(6, 24, 6, 6))
}
save_fig <- function(p, name, w, h, data = NULL) {
  ggsave(file.path(out, paste0(name, ".png")), p, width = w, height = h, dpi = 300, bg = "white")
  ggsave(file.path(out, paste0(name, ".pdf")), p, width = w, height = h, bg = "white")
  if (!is.null(data)) write_csv(data, file.path(out, paste0(name, "_data.csv")))
  cat("  ", name, "\n")
}
q_date <- function(q) as.Date(paste0(substr(q, 1, 4), "-", sprintf("%02d", (as.integer(substr(q, 6, 6)) - 1) * 3 + 1), "-01"))

# ---- N1 sociograms, 2 x 3 ------------------------------------------------------------------------------------------
FORUM_AI <- "r/antiai or r/accelerate"
GROUP_COLS <- c(setNames(COUNTERPART_COL, FORUM_AI), "Other AI communities" = "#882255",
                HOME_BASE_COLS[c("Politics", "Tech", "Work and creative", "Environment", "State and local", "AskReddit",
                                 "Other", "No other activity in the sample")])
GROUP_LAB <- setNames(names(GROUP_COLS), names(GROUP_COLS))
GROUP_LAB["No other activity in the sample"] <- "No other activity\nin the 150 subreddits"
TIER_LAB <- c("regular" = "Regular: 5+ in 2+ months of the quarter", "occasional" = "Occasional: 2-4",
              "one-off" = "One-off: 1 post or comment that quarter")

home_group <- function(home, ai_sub) {
  home[is.na(home) | home == "Only this forum (in the sample)"] <- "No other activity in the sample"
  ai_sub <- if (is.null(ai_sub)) rep("", length(home)) else tolower(ifelse(is.na(ai_sub), "", ai_sub))
  g <- ifelse(home == "AI communities", ifelse(ai_sub %in% c("antiai", "accelerate"), FORUM_AI, "Other AI communities"),
              home)
  ifelse(g %in% names(GROUP_COLS), g, "Other")
}

panels <- list(); info <- list()
for (f in FORUMS) {
  files <- list.files(smp, pattern = sprintf("^%s_[0-9]{4}Q[1-4]_sample_edges\\.csv\\.gz$", f))
  qs <- sort(setdiff(unique(sub(sprintf("^%s_([0-9]{4}Q[1-4])_.*$", f), "\\1", files)), PARTIAL))
  if (!length(qs)) { cat("  no sociogram samples for r/", f, " in ", smp, " (run 12_mixing.py)\n", sep = ""); next }
  for (k in seq_along(unique(c(head(qs, 1), tail(qs, 1))))) {
    q <- unique(c(head(qs, 1), tail(qs, 1)))[k]
    e <- read.csv(gzfile(file.path(smp, sprintf("%s_%s_sample_edges.csv.gz", f, q))),
                  colClasses = c(user_a = "character", user_b = "character"))
    v <- read.csv(gzfile(file.path(smp, sprintf("%s_%s_sample_nodes.csv.gz", f, q))), colClasses = c(user = "character"))
    if (nrow(e) == 0) next
    g <- graph_from_data_frame(e, directed = FALSE, vertices = v)
    iso <- sum(degree(g) == 0)
    g <- delete_vertices(g, degree(g) == 0)
    set.seed(7847)                                              # the same seed and layout as 13, so shapes match X6
    lay <- layout_with_fr(g, weights = E(g)$weight_frac / max(E(g)$weight_frac))
    # each panel to the unit square, robustly: a few far-flung users (tied to one or two others) would otherwise squash the
    # rest into a corner, so distances from the centre are capped at the 99th percentile (those users sit on the rim)
    lay <- sweep(lay, 2, apply(lay, 2, median))
    r <- sqrt(rowSums(lay^2)); r99 <- max(quantile(r, 0.99), 1e-9)
    lay <- lay * pmin(1, r99 / pmax(r, 1e-9)) / r99 / 2 + 0.5
    row <- if (k == 1 && length(qs) > 1) "first" else "latest"
    lab <- sprintf("r/%s, %s (%s full quarter)\n%d commenters with ties, %d without", f, q,
                   if (row == "first") "first" else "latest", vcount(g), iso)
    xy <- data.frame(panel = lab, forum = f, quarter = q, row = row, user = V(g)$name, x = lay[, 1], y = lay[, 2],
                     items = pmax(1, V(g)$items, na.rm = TRUE), tier = V(g)$tier,
                     group = home_group(V(g)$home, vertex_attr(g, "ai_sub")))
    el <- igraph::as_data_frame(g, what = "edges")
    i <- match(el$from, xy$user); j <- match(el$to, xy$user)
    panels[[lab]] <- list(nodes = xy, edges = data.frame(panel = lab, x = xy$x[i], y = xy$y[i], xend = xy$x[j], yend = xy$y[j]))
    info[[lab]] <- data.frame(panel = lab, forum = f, quarter = q, row = row)
  }
}
if (length(panels)) {
  info <- bind_rows(info) |> mutate(forum = factor(forum, levels = FORUMS), row = factor(row, levels = c("first", "latest"))) |>
    arrange(row, forum)
  nodes <- bind_rows(lapply(panels, `[[`, "nodes")) |>
    mutate(panel = factor(panel, levels = info$panel), group = factor(group, levels = names(GROUP_COLS)),
           tier = factor(tier, levels = names(TIER_LAB)))
  nodes <- nodes[order(nodes$group == "No other activity in the sample", decreasing = TRUE), ]   # light points underneath
  edges <- bind_rows(lapply(panels, `[[`, "edges")) |> mutate(panel = factor(panel, levels = info$panel))
  firsts <- info |> filter(row == "first") |> mutate(t = sprintf("r/%s %s", forum, quarter)) |> pull(t)
  latest <- paste(unique(info$quarter[info$row == "latest"]), collapse = ", ")
  p <- ggplot() +
    geom_segment(data = edges, aes(x, y, xend = xend, yend = yend), colour = "grey55", alpha = 0.05, linewidth = 0.15) +
    geom_point(data = nodes, aes(x, y, fill = group, size = items, shape = tier), colour = "white", stroke = 0.2) +
    facet_wrap(~panel, ncol = 3, drop = FALSE) +
    scale_fill_manual(values = GROUP_COLS, labels = GROUP_LAB, name = "Most active outside the forum", drop = FALSE) +
    scale_shape_manual(values = c("regular" = 21, "occasional" = 22, "one-off" = 24), labels = TIER_LAB, name = NULL) +
    scale_size(trans = "log10", range = c(0.4, 3.5), name = "Posts and comments\nin the forum") +
    coord_equal(clip = "off") +
    guides(fill = guide_legend(order = 1, override.aes = list(shape = 21, size = 3.5)),
           shape = guide_legend(order = 2, override.aes = list(size = 2.5, fill = "grey50")),
           size = guide_legend(order = 3, override.aes = list(shape = 21, fill = "grey60"))) +
    labs(title = "Who comments in each forum: a random sample of commenters, coloured by where else they are most active",
         subtitle = sprintf("Top row: each forum's first full quarter in the data. Bottom row: %s. Ties = comments in the same threads", latest),
         caption = cap(paste(
           "Each point is one pseudonymous user; no users are identified. The panels are not on a common clock: the first",
           paste0("quarters differ (", paste(firsts, collapse = ", "), ") because the forums began at different times."),
           "Users far from the centre of a panel are drawn on its rim. Each panel is a random sample of about 750 commenters (300 regulars, 300 occasional, 150 one-off), so the",
           "spread of a panel does not show the forum's size, and the samples over-represent regulars relative to all commenters.",
           "Home community = the community group where a user posted and commented most outside the forum that quarter, among",
           "the 150 subreddits (AskReddit only if it is their only other community); a user active in several groups shows only",
           "the largest. The groups are broad: Politics combines general, partisan, ideological and cross-partisan Q&A subreddits.",
           SOURCE))) +
    theme_void(base_size = 11) +
    theme(legend.position = "right", plot.title = element_text(face = "bold"),
          plot.subtitle = element_text(colour = "grey30", margin = margin(b = 10)),
          plot.caption = element_text(colour = "grey45", hjust = 0, size = 8), plot.title.position = "plot",
          plot.caption.position = "plot", strip.text = element_text(face = "bold", hjust = 0, size = 9.5, margin = margin(b = 4)),
          panel.spacing = unit(14, "pt"), plot.margin = margin(8, 8, 8, 8),
          panel.border = element_rect(colour = "grey85", fill = NA, linewidth = 0.3))
  comp <- nodes |> count(panel, forum, quarter, group, name = "users", .drop = TRUE) |> group_by(panel) |>
    mutate(share = round(users / sum(users), 4)) |> ungroup() |> mutate(panel = sub("\n.*$", "", panel))
  save_fig(p, "N1_sociograms", w = 16, h = 11, data = comp)
}

# ---- N2 political participation, redrawn from 18 ---------------------------------------------------------------------
pd_root <- file.path(outputs, "political_drift")
cmpf <- file.path(pd_root, "comparison.csv")
if (!file.exists(cmpf)) {
  cat("  missing", cmpf, "(run 18_political_drift.py)\n")
} else {
  cmp <- read_csv(cmpf, show_col_types = FALSE)
  fcols <- setdiff(names(cmp), c("measure", "population", "quarter"))
  d <- cmp |> filter(measure %in% c("any_political", "partisan"), !quarter %in% PARTIAL) |>
    pivot_longer(all_of(fcols), names_to = "forum", values_to = "share") |> filter(!is.na(share)) |>
    mutate(date = q_date(quarter),
           measure = factor(measure, levels = c("any_political", "partisan"),
                            labels = c("Active in any political subreddit", "Active in a partisan subreddit")),
           population = factor(population, levels = c("all participants", "regulars"),
                               labels = c("All participants", "Regulars (5+ posts and comments in 2+ months)")))
  base <- tail(fcols, 1)                                   # 18 puts the baseline forum last
  FCOLS <- setNames(c("#1F4E79", "#DDAA33", "#117733", "#CC6677")[seq_along(fcols)], fcols)
  FCOLS[base] <- "#999999"
  # 18's endpoint split for all participants: how much of the change is the same users changing
  note <- character()
  for (fo in fcols) {
    ep <- file.path(pd_root, sub("^r/", "", fo), "endpoints.csv")
    if (!file.exists(ep)) ep <- file.path(pd_root, tolower(sub("^r/", "", fo)), "endpoints.csv")
    if (!file.exists(ep)) next
    r <- read_csv(ep, show_col_types = FALSE) |> filter(population == "all participants", measure == "any_political")
    if (nrow(r)) note <- c(note, sprintf("%s: %.0f%% in %s, %.0f%% in %s (%+.0f points: %+.0f within users, %+.0f turnover)",
                                         fo, 100 * r$share_a, r$quarter_from, 100 * r$share_b, r$quarter_to,
                                         100 * (r$share_b - r$share_a), 100 * r$within, 100 * r$turnover))
  }
  elect <- data.frame(xmin = q_date("2024Q3"), xmax = q_date("2025Q2") - 1)   # campaign, election and inauguration
  p <- ggplot(d, aes(date, share, colour = forum, linetype = population)) +
    geom_rect(data = elect, aes(xmin = xmin, xmax = xmax, ymin = -Inf, ymax = Inf), inherit.aes = FALSE,
              fill = "grey92", colour = NA) +
    geom_line(linewidth = 0.9) + geom_point(data = \(x) filter(x, population == levels(population)[1]), size = 1.1) +
    facet_wrap(~measure, nrow = 1, scales = "free_y") +
    scale_x_date(date_breaks = "1 year", date_labels = "%Y", expand = expansion(mult = 0.02)) +
    scale_y_continuous(labels = percent_format(accuracy = 1), limits = c(0, NA), expand = expansion(mult = c(0, 0.05))) +
    scale_colour_manual(values = FCOLS, name = NULL) +
    scale_linetype_manual(values = c("solid", "22"), name = NULL) +
    labs(title = "Political participation fell across Reddit after the 2024 election, in r/technology and the r/AskReddit baseline alike",
         subtitle = "Share of each forum's participants who also posted or commented in political subreddits the same quarter",
         x = NULL, y = "Share of participants",
         caption = cap(paste(c(
           "Shaded: 2024Q3-2025Q1 (US election campaign, election and inauguration).",
           sprintf("%s is the baseline: a fall there too is Reddit-wide, not particular to the forum.", base),
           "Political subreddits: general, partisan, ideological and cross-partisan Q&A among the 150. Partisan: r/democrats,",
           "r/Liberal, r/progressive, r/Conservative, r/Republican. Quarters with fewer than 100 participants, and cells under",
           "10 users, left out.", if (length(note)) paste0("Any political, all participants: ", paste(note, collapse = "; "), "."),
           SOURCE), collapse = " "))) +
    theme_memo() + theme(legend.position = "bottom", legend.box = "vertical", legend.spacing.y = unit(0, "pt"),
                         panel.spacing = unit(22, "pt"), legend.key.width = unit(26, "pt"))
  save_fig(p, "N2_political_participation", w = 12, h = 5.6, data = d |> select(measure, population, forum, quarter, share))
}

# ---- N3 political discussion of AI by type of community, from 27 ------------------------------------------------------
sp_root <- file.path(outputs, "spillover")
volf <- file.path(sp_root, "volume.csv"); shf <- file.path(sp_root, "shares.csv")
if (!file.exists(volf) || !file.exists(shf)) {
  cat("  missing", volf, "or", shf, "(run 27_spillover.R)\n")
} else {
  PERIOD_MONTHS <- c("before ChatGPT" = 13, "Dec 2022-2023" = 13, "2024" = 12, "2025" = 12, "2026 (Jan-Oct)" = 10)
  SPACES <- c("Political subreddits", "Tech", "State and local", "Environment", "Work and creative", "AskReddit")
  KINDS <- c("Other discussion of AI", "Politicized (policy topics, no politicians)",
             "Overtly political (politicians, parties, elections)")
  KIND_COLS <- setNames(c("#DDDDDD", "#E07B39", "#1F4E79"), KINDS)
  vol <- read_csv(volf, show_col_types = FALSE) |> filter(measure == "texts about AI") |> select(space, period, total = est)
  shr <- read_csv(shf, show_col_types = FALSE) |> filter(measure %in% c("either", "national_politics")) |>
    select(space, period, measure, est) |> pivot_wider(names_from = measure, values_from = est)
  d <- inner_join(vol, shr, by = c("space", "period")) |> filter(space %in% SPACES, period %in% names(PERIOD_MONTHS)) |>
    mutate(per_month = total / PERIOD_MONTHS[period],
           `Overtly political (politicians, parties, elections)` = per_month * national_politics,
           `Politicized (policy topics, no politicians)` = per_month * (either - national_politics),
           `Other discussion of AI` = per_month * (1 - either),
           political_share = either)
  if (nrow(d)) {
    long <- d |> pivot_longer(all_of(KINDS), names_to = "kind", values_to = "texts") |>
      mutate(kind = factor(kind, levels = KINDS), space = factor(space, levels = SPACES),
             period = factor(period, levels = names(PERIOD_MONTHS)))
    long <- long |> group_by(space, period) |> mutate(share = texts / sum(texts)) |> ungroup()
    lab <- d |> mutate(space = factor(space, levels = SPACES), period = factor(period, levels = names(PERIOD_MONTHS)),
                       vol = ifelse(per_month < 1000, as.character(round(per_month)),
                                    label_number(scale_cut = cut_short_scale(), accuracy = 0.1)(per_month)))
    p <- ggplot(long, aes(period, share, fill = kind)) + geom_col(width = 0.7) +
      geom_text(data = lab, aes(period, political_share / 2, label = percent(political_share, accuracy = 1)),
                inherit.aes = FALSE, size = 2.8, colour = "white", fontface = "bold") +
      geom_text(data = lab, aes(period, 1, label = vol), inherit.aes = FALSE, vjust = -0.5, size = 2.7, colour = "grey30") +
      facet_wrap(~space, ncol = 3) +
      scale_y_continuous(labels = percent, breaks = seq(0, 1, 0.25), limits = c(0, 1.08), expand = c(0, 0)) +
      scale_x_discrete(labels = function(x) sub(" \\(", "\n(", sub("Dec 2022-2023", "Dec 2022-\n2023", sub("before ChatGPT", "before\nChatGPT", x)))) +
      scale_fill_manual(values = KIND_COLS, name = NULL, breaks = rev(KINDS)) +
      labs(title = "Political discussion of AI has grown, in non-political communities as well as political ones",
           subtitle = "Share of texts about AI by kind, by type of community and period. In the bars: share politicized or overtly political. Above: texts about AI per month",
           x = NULL, y = "Share of texts about AI",
           caption = cap(paste(
             "Texts about AI per month are estimates of keyword-matched posts and comments judged about AI by the model,",
             "weighted to their population; per month because the periods differ in length (2026 runs January to October).",
             "Politicized: at least one of law and regulation, data centers, labor and automation, economy and capitalism,",
             "privacy and surveillance, military and national security, without national politics. Overtly political: national",
             "politics (with or without those topics). Coded by claude-haiku-5-5 (LLM classification, codebook v2).",
             "Source: Reddit (Arctic Shift archive), 149 subreddits, Nov 2021-Oct 2026."))) +
      theme_memo() + theme(legend.position = "top", panel.spacing = unit(16, "pt"), axis.text.x = element_text(size = 7.5))
    save_fig(p, "N3_political_discussion_by_community", w = 12, h = 7.5,
             data = long |> select(space, period, kind, texts) |> mutate(texts = round(texts)) |>
               left_join(d |> select(space, period, political_share), by = c("space", "period")))
  }
}

# ---- N4 Reddit feed changes, with r/TheoryOfReddit's discussion of them ----------------------------------------------
# Dated changes (sources in the project's case file, reddit-feed-changes-case-file.md). Check before citing.
FEED_EVENTS <- tibble::tribble(
  ~date,         ~label,
  "2021-07-15",  "Home feed 'Best' sort\nranked by machine learning",
  "2022-02-24",  "Discover tab\n(recommendations)",
  "2023-07-01",  "Third-party apps shut\n(API pricing)",
  "2024-03-21",  "IPO",
  "2025-12-01",  "r/all removed\nfrom apps",
  "2026-04-02",  "r/all\ndeprecated",
  "2026-10-28",  "For You and\nFollowing feeds"
) |> mutate(date = as.Date(date), n = row_number(), hj = ifelse(n == max(n), 0.85, 0.5))
tor_f <- file.path(outputs, "tor_feed", "monthly_mentions.csv")
cap_n4 <- "Dated changes from Reddit's announcements, shareholder letters and press coverage; see the project case file."
# Categories and labels come from config/tor_feed_keywords.csv, in its order. API discussion is included in N4;
# bots get a chart of their own (N4b) because their volume hides the rest.
TOR_SEPARATE <- "bots"
TOR_COLS <- c("#1F4E79", "#4E9AC7", "#A6CEE3", "#E08E45", "#7F7F7F")
tor_plot <- function(d, title, subtitle, caption_lead, fills) {
  part <- d |> filter(months < 3) |> distinct(q, months)
  ytop <- max(d |> group_by(date) |> summarise(t = sum(per_1000)) |> pull(t), na.rm = TRUE)
  ev <- FEED_EVENTS |> mutate(y = ytop * (1.04 + 0.11 * ((n - 1) %% 3)))
  ggplot(d, aes(date, per_1000)) +
    geom_vline(data = FEED_EVENTS, aes(xintercept = date), linetype = "22", colour = "grey55", linewidth = 0.4) +
    geom_col(aes(fill = label), width = 80, show.legend = length(fills) > 1) +
    geom_label(data = ev, aes(date, y, label = label, hjust = hj), size = 2.5, lineheight = 0.9, label.size = 0,
               fill = "white", colour = "grey20", vjust = 0) +
    scale_fill_manual(values = fills, breaks = names(fills), name = NULL) +
    scale_x_date(date_breaks = "1 year", date_labels = "%Y", limits = c(as.Date("2019-10-01"), as.Date("2027-02-01")),
                 expand = expansion(mult = 0.01)) +
    scale_y_continuous(expand = expansion(mult = c(0, 0.45))) +
    guides(fill = guide_legend(nrow = 1)) +
    labs(title = title, subtitle = subtitle, x = NULL, y = "Mentions per 1,000 posts and comments",
         caption = cap(paste(cap_n4, caption_lead, "Bot notices (AutoModerator) are excluded.",
                             if (nrow(part)) paste0("Partial quarters: ", paste0(part$q, " (", part$months, " month",
                                                                                 ifelse(part$months > 1, "s", ""), ")", collapse = ", "), ".") else "",
                             "Users' perceptions of change, not evidence of how the platform works.",
                             "Source: Reddit (Arctic Shift archive), r/TheoryOfReddit."))) +
    theme_memo() + theme(legend.position = "top", legend.justification = "left")
}
if (file.exists(tor_f)) {
  tk <- read_csv("config/tor_feed_keywords.csv", show_col_types = FALSE) |> filter(include == "yes", category != "exclude")
  TOR_CATS <- tk |> distinct(category, label)
  raw <- read_csv(tor_f, show_col_types = FALSE)
  tor <- raw |> mutate(q = paste0(substr(month, 1, 4), "Q", (as.integer(substr(month, 6, 7)) - 1) %/% 3 + 1)) |>
    group_by(q) |> summarise(months = n_distinct(month), across(c(texts, any_of(TOR_CATS$category)), sum), .groups = "drop") |>
    mutate(date = q_date(q) + 45) |> filter(date >= as.Date("2019-01-01")) |>
    pivot_longer(any_of(TOR_CATS$category), names_to = "category", values_to = "n") |>
    left_join(TOR_CATS, by = "category") |> mutate(per_1000 = 1000 * n / pmax(texts, 1))
  feed_cats <- TOR_CATS |> filter(!category %in% TOR_SEPARATE)
  # Retain the existing feed colours and give API discussion its own purple.
  non_api <- feed_cats$category != "api"
  feed_fills <- setNames(rep("#7B5EA7", nrow(feed_cats)), feed_cats$label)
  feed_fills[non_api] <- TOR_COLS[seq_len(sum(non_api))]
  feed <- tor |> filter(category %in% feed_cats$category) |> mutate(label = factor(label, levels = rev(feed_cats$label)))
  p <- tor_plot(feed, "Reddit's move to a recommendation-driven feed, and r/TheoryOfReddit's discussion of it",
                "Mentions of each issue in r/TheoryOfReddit, per 1,000 posts and comments, by quarter",
                paste("Terms in config/tor_feed_keywords.csv, chosen for precision over recall; a text that mentions",
                      "two issues counts in both. API discussion is included here; bots are shown separately (N4b)."),
                feed_fills)
  save_fig(p, "N4_feed_changes_timeline", w = 12, h = 6, data = feed |> select(q, months, category, texts, n, per_1000))
  sep_cats <- TOR_CATS |> filter(category %in% TOR_SEPARATE)
  if (nrow(sep_cats)) {
    sep <- tor |> filter(category %in% sep_cats$category) |> mutate(label = factor(label, levels = rev(sep_cats$label)))
    p <- tor_plot(sep, "Bots in r/TheoryOfReddit's discussion of Reddit",
                  "Mentions of bots per 1,000 r/TheoryOfReddit posts and comments, by quarter, with Reddit's feed changes",
                  "Terms in config/tor_feed_keywords.csv, chosen for precision over recall.",
                  setNames(rep("#7F7F7F", nrow(sep_cats)), sep_cats$label))
    save_fig(p, "N4b_bots", w = 12, h = 5, data = sep |> select(q, months, category, texts, n, per_1000))
  }
} else {
  ev <- FEED_EVENTS |> mutate(y = ifelse(n %% 2 == 1, 1, -1))
  p <- ggplot(ev) +
    geom_hline(yintercept = 0, colour = "grey40") +
    geom_segment(aes(x = date, xend = date, y = 0, yend = y * 0.6), colour = "grey55") +
    geom_point(aes(date, 0), size = 2.5, colour = "#1F4E79") +
    geom_label(aes(date, y * 0.62, label = paste0(format(date, "%b %Y"), "\n", label), vjust = ifelse(y > 0, 0, 1)),
               size = 2.8, lineheight = 0.9, label.size = 0, fill = "white", colour = "grey20") +
    scale_x_date(date_breaks = "1 year", date_labels = "%Y", limits = as.Date(c("2021-01-01", "2027-03-01"))) +
    scale_y_continuous(limits = c(-1.6, 1.6)) +
    labs(title = "Reddit's feed became recommendation-driven gradually, from 2021",
         subtitle = "Documented changes to how Reddit chooses what users see", x = NULL, y = NULL,
         caption = cap(paste(cap_n4, "Run 29_tor_feed_mentions.py to add r/TheoryOfReddit's discussion of the changes."))) +
    theme_memo() + theme(axis.line.y = element_blank(), axis.text.y = element_blank(), axis.ticks.y = element_blank())
  save_fig(p, "N4_feed_changes_timeline", w = 12, h = 4.5)
}
cat("Done.\n")
