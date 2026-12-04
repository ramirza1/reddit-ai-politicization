# =============================================================================
# 13 - Figures: who meets whom in each forum's threads, by home community (from 12_mixing.py)
#
#   source("scripts/13_mixing_figures.R")                 # in RStudio, from the .Rproj
#   Rscript scripts/13_mixing_figures.R --config config/paths.yaml
#
# Home community = the community type where a user is most active OUTSIDE the forum that quarter (AskReddit only
# when it is their only other community; "No other activity" = none elsewhere in the 150 subreddits). The forum itself
# never counts, so the AI groups (critical, debate, pro-AI, products and tools) always mean other AI communities.
# Ties = commenting in the same threads (each thread adds 1/(n-1) to each pair of its n commenters).
#
#   X1  who comments in each forum, by home community, by quarter (one figure per forum, panels by tier)
#   X2  mixing: ties between home communities, observed vs expected if ties ignored community (latest quarter)
#   X3  assortativity over time: do people mostly meet their own community? (0 = random, 1 = only their own)
#   X4  ties reaching other communities, by home community: observed vs expected under random mixing
#   X5  which communities comment in which threads (by post flair), latest quarter
#   X7  is the forum participants' main community? Share of each tier doing most of their posting there, by quarter
#   X6  sociograms: a random sample of commenters, coloured by home community (the counterpart forum and top AI
#       subreddits named); X6b the same coloured by how much of each user's activity is in the forum; first and
#       latest full quarter
#
# --split-politics (after 12_mixing.py --split-politics): the same figures with Politics split into left, right and
# general, read from outputs/mixing_politics/, plus
#   P1  partisans in each forum: share of commenters whose home is partisan left, partisan right or non-partisan politics
#   P2  where political users post: their posts and comments in the forum vs in political subreddits, by lean
#   P3  do left and right meet? Left-right ties in each forum's threads, observed vs expected, by quarter
#   P4  (both modes) do r/technology commenters whose home is political or state and local also post in partisan
#       subreddits? Partisan left / right / both / other political only / none, latest full quarter (--p4-forum to
#       change the forum); P4b the same users: which political subreddits, by name
#
# Aggregate tables come from outputs/mixing/; the sociogram samples (pseudonymous) from work_root/networks/mixing/.
# Figures go to outputs/figures/mixing/<run id>/ with a data CSV for each (none for the sociograms).
# Packages: install.packages(c("ggplot2", "dplyr", "tidyr", "readr", "scales", "yaml", "igraph"))
# =============================================================================

suppressPackageStartupMessages({
  library(ggplot2); library(dplyr); library(tidyr); library(readr); library(scales); library(yaml); library(igraph)
})
source("scripts/home_groups.R")                   # sociogram colours and labels, shared with 10

args <- commandArgs(trailingOnly = TRUE)
cfg_path <- if ("--config" %in% args) args[match("--config", args) + 1] else "config/paths.yaml"
split_pol <- "--split-politics" %in% args
tag <- if (split_pol) "mixing_politics" else "mixing"
paths <- yaml::read_yaml(cfg_path)
outputs <- if (is.null(paths$outputs_root)) "outputs" else paths$outputs_root
mix <- file.path(outputs, tag); smp <- file.path(paths$work_root, "networks", tag)
out <- file.path(outputs, "figures", tag, format(Sys.time(), "%Y%m%d_%H%M%S"))
dir.create(out, recursive = TRUE, showWarnings = FALSE)

FORUMS <- c("antiai", "technology", "accelerate")
ONLY <- "No other activity in the sample"
POL_SPLIT <- c("Politics: left", "Politics: right", "Politics: non-partisan")
HOME_COLS <- c("AI communities" = "#882255", HOME_BASE_COLS)
HOME_COLS <- if (split_pol) HOME_COLS[names(HOME_COLS) != "Politics"] else HOME_COLS[!names(HOME_COLS) %in% POL_SPLIT]
HOME_LAB <- setNames(names(HOME_COLS), names(HOME_COLS))
HOME_LAB["No other activity in the sample"] <- "No other activity\nin the 150 subreddits"
TIER_LAB <- c("one-off" = "One-off: 1 post or comment that quarter",
              "occasional" = "Occasional: 2-4",
              "regular" = "Regular: 5+ in 2+ months of the quarter")
PARTIAL <- c("2021Q4", "2026Q4")
SOURCE <- paste("Source: Reddit (Arctic Shift archive), 150 subreddits, Nov 2021-Oct 2026; pseudonymous user tables, aggregates only.",
                "Home community: where a user is most active outside the forum that quarter (the forum itself never counts; AskReddit only if it is their only other community).")

theme_memo <- function(base = 11) {
  theme_minimal(base_size = base) +
    theme(plot.title = element_text(face = "bold", size = base + 1.5), plot.subtitle = element_text(colour = "grey30"),
          plot.caption = element_text(colour = "grey45", size = base - 3, hjust = 0),
          plot.title.position = "plot", plot.caption.position = "plot",
          axis.line = element_line(colour = "black", linewidth = 0.4), axis.ticks = element_line(colour = "black", linewidth = 0.4),
          axis.text = element_text(colour = "grey15"), panel.grid = element_blank(),
          strip.text = element_text(face = "bold", hjust = 0), plot.margin = margin(6, 24, 6, 6))
}
save_fig <- function(p, name, w = 10, h = 6, data = NULL) {
  ggsave(file.path(out, paste0(name, ".png")), p, width = w, height = h, dpi = 300, bg = "white")
  ggsave(file.path(out, paste0(name, ".pdf")), p, width = w, height = h, bg = "white")
  if (!is.null(data)) write_csv(data, file.path(out, paste0(name, "_data.csv")))
  cat("  ", name, "\n")
}
rd <- function(f) { p <- file.path(mix, f); if (file.exists(p)) read_csv(p, show_col_types = FALSE) else { cat("  missing", f, "\n"); NULL } }
q_date <- function(q) if (!length(q)) as.Date(character()) else as.Date(paste0(substr(q, 1, 4), "-", sprintf("%02d", (as.integer(substr(q, 6, 6)) - 1) * 3 + 1), "-01"))
x_quarters <- function() scale_x_date(date_breaks = "6 months", date_labels = "%b\n%Y", expand = expansion(mult = 0.02))
full_q <- function(q) sort(setdiff(unique(q), PARTIAL))
cap <- function(x) wrap_format(160)(x)

comp <- rd("home_composition.csv"); mm <- rd("mixing_matrix.csv"); asr <- rd("assortativity.csv"); prim <- rd("primary_forum.csv")
ei <- rd("ei_by_group.csv"); thm <- rd("thread_mix.csv")
cat("Figures to", out, "\n")

for (f in FORUMS) {
  F <- paste0("r/", f)
  # ---- X1 composition
  if (!is.null(comp)) {
    d <- comp |> filter(forum == f, !quarter %in% PARTIAL, !is.na(users)) |> group_by(quarter, tier) |>
      mutate(share = users / sum(users, na.rm = TRUE)) |> ungroup() |>
      mutate(date = q_date(quarter), home = factor(home, levels = names(HOME_COLS)),
             tier = factor(TIER_LAB[tier], levels = TIER_LAB))
    if (nrow(d)) {
      p <- ggplot(d, aes(date, share, fill = home)) + geom_col(width = 80) + facet_wrap(~tier, nrow = 1) +
        x_quarters() + scale_y_continuous(labels = percent, expand = c(0, 0)) +
        scale_fill_manual(values = HOME_COLS, labels = HOME_LAB, name = NULL) +
        labs(title = sprintf("Where %s's commenters come from", F),
             subtitle = "Share of the forum's commenters by home community, by quarter and by how active they were in the forum",
             x = NULL, y = "Share of commenters", caption = cap(SOURCE)) +
        theme_memo() + theme(legend.position = "bottom", panel.spacing = unit(16, "pt"), axis.text.x = element_text(size = 7))
      save_fig(p, paste0("X1_home_composition_", f), w = 13, h = 5.8, data = d |> select(quarter, tier, home, users, share))
    }
  }
  # ---- X2 mixing heatmap, latest full quarter
  if (!is.null(mm)) {
    q <- tail(full_q(mm$quarter[mm$forum == f]), 1)
    d <- mm |> filter(forum == f, quarter %in% q, version == "all commenters", !is.na(ratio))
    if (nrow(d)) {
      present <- intersect(names(HOME_COLS), unique(c(d$home_a, d$home_b)))     # communities with commenters
      d <- bind_rows(d, d |> filter(home_a != home_b) |> rename(home_a = home_b, home_b = home_a)) |>
        mutate(home_a = factor(home_a, levels = present), home_b = factor(home_b, levels = rev(present)),
               lr = log2(pmax(ratio, 1 / 8)))
      p <- ggplot(d, aes(home_a, home_b, fill = lr)) + geom_tile(colour = "white") +
        geom_text(aes(label = sprintf("%.1f", ratio)), size = 3) +
        scale_fill_gradient2(low = "#4477AA", mid = "white", high = "#CC3311", midpoint = 0, limits = c(-3, 3),
                             breaks = c(-2, -1, 0, 1, 2), labels = c("0.25", "0.5", "1", "2", "4"),
                             name = "Observed /\nexpected") +
        scale_x_discrete(labels = HOME_LAB) + scale_y_discrete(labels = HOME_LAB) +
        labs(title = sprintf("Who meets whom in %s threads, %s", F, q),
             subtitle = "Tie weight between home communities compared with what we'd see if people met regardless of community (1 = as expected)",
             x = NULL, y = NULL, caption = cap(paste(SOURCE, "Diagonal: ties within a community. Red: more than expected; blue: fewer."))) +
        theme_memo(10) + theme(axis.text.x = element_text(angle = 35, hjust = 1), axis.line = element_blank(), axis.ticks = element_blank())
      save_fig(p, paste0("X2_mixing_", f), w = 9.5, h = 7.5, data = d |> select(home_a, home_b, tie_share, expected_share, ratio))
    }
  }
  # ---- X4 external ties vs expected
  if (!is.null(ei) && !is.null(mm)) {
    q <- tail(full_q(ei$quarter[ei$forum == f]), 1)
    m <- mm |> filter(forum == f, quarter %in% q, version == "all commenters")
    if (nrow(m)) {
      a <- bind_rows(m |> transmute(home = home_a, s = ifelse(home_a == home_b, tie_share, tie_share / 2)),
                     m |> filter(home_a != home_b) |> transmute(home = home_b, s = tie_share / 2)) |>
        group_by(home) |> summarise(a = sum(s), .groups = "drop")
      d <- ei |> filter(forum == f, quarter %in% q) |> left_join(a, by = "home") |>
        mutate(expected = 1 - a, home = factor(home, levels = rev(names(HOME_COLS))),
               tier = factor(tier, levels = names(TIER_LAB)))
      EXP_LAB <- "Expected if people met regardless of home community"
      p <- ggplot(d, aes(external_share, home)) +
        geom_segment(aes(x = expected, xend = external_share, yend = home), colour = "grey75") +
        geom_point(aes(x = expected, shape = EXP_LAB), size = 6, colour = "#CC3311") +
        geom_point(aes(colour = tier), size = 2.8) +
        scale_colour_manual(values = c("one-off" = "#AAAAAA", "occasional" = "#88CCEE", "regular" = "#1F4E79"),
                            labels = TIER_LAB, name = "Observed:") +
        scale_shape_manual(values = setNames(124, EXP_LAB), name = NULL) +
        guides(colour = guide_legend(order = 1), shape = guide_legend(order = 2)) +
        scale_y_discrete(labels = HOME_LAB) + scale_x_continuous(labels = percent, limits = c(0, 1)) +
        labs(title = sprintf("How far %s commenters' ties reach beyond their own community, %s", F, q),
             subtitle = paste("Dots: of all the tie weight a group's members have in the forum's threads, the share that is with people from other home communities.",
                              "Red bar: the share expected if people met regardless of home community (1 minus the group's share of all tie weight).",
                              "Dot left of the bar: the group meets its own community more than chance would give.", sep = "\n"),
             x = "Share of ties with other communities", y = NULL, caption = cap(SOURCE)) +
        theme_memo(10) + theme(legend.position = "bottom")
      save_fig(p, paste0("X4_external_ties_", f), w = 10.5, h = 6.2, data = d |> select(home, tier, users, external_share, expected, mean_ei))
    }
  }
  # ---- X5 thread mix by flair
  if (!is.null(thm)) {
    q <- tail(full_q(thm$quarter[thm$forum == f]), 1)
    d <- thm |> filter(forum == f, quarter %in% q)
    if (nrow(d)) {
      hc <- intersect(names(HOME_COLS), names(d))
      long <- d |> select(flair, threads, mean_diversity, all_of(hc)) |>
        pivot_longer(all_of(hc), names_to = "home", values_to = "share") |> mutate(share = coalesce(share, 0)) |>
        mutate(home = factor(home, levels = names(HOME_COLS)),
               flair = reorder(paste0(flair, "  (", threads, " threads)"), threads))
      p <- ggplot(long, aes(share, flair, fill = home)) + geom_col(width = 0.8) +
        scale_fill_manual(values = HOME_COLS, labels = HOME_LAB, name = NULL) +
        scale_x_continuous(labels = percent, expand = c(0, 0)) +
        labs(title = sprintf("Which communities comment in which %s threads, %s", F, q),
             subtitle = "Share of comments in threads of each post flair, by commenters' home community",
             x = "Share of comments", y = NULL, caption = cap(SOURCE)) +
        theme_memo(10) + theme(legend.position = "bottom")
      save_fig(p, paste0("X5_thread_mix_", f), w = 11, h = 6.5, data = d)
    }
  }
}

# ---- X3 assortativity over time
if (!is.null(asr)) {
  d <- asr |> filter(!quarter %in% PARTIAL) |>
    mutate(forum = factor(paste0("r/", forum), levels = paste0("r/", FORUMS)), date = q_date(quarter))
  p <- ggplot(d, aes(date, assortativity, colour = forum, linetype = version)) + geom_hline(yintercept = 0, colour = "grey60") +
    geom_line(linewidth = 0.9) + geom_point(size = 1.3) + x_quarters() +
    scale_colour_manual(values = c("r/antiai" = "#882255", "r/technology" = "#4477AA", "r/accelerate" = "#DDAA33"), name = NULL) +
    scale_linetype_manual(values = c("all commenters" = "solid", "regulars only" = "22"), name = NULL) +
    labs(title = "Do commenters mostly meet their own community?",
         subtitle = "Assortativity by home community in each forum's threads: 0 = people meet regardless of community; 1 = only their own",
         x = NULL, y = "Assortativity", caption = cap(SOURCE)) +
    theme_memo() + theme(legend.position = "top", axis.text.x = element_text(size = 7))
  save_fig(p, "X3_assortativity", w = 11, h = 5, data = d |> select(-date))
}

# ---- X7 is the forum their main community? Share of participants doing most of their posting and commenting there
if (!is.null(prim)) {
  d <- prim |> filter(!quarter %in% PARTIAL, users >= 100) |>
    mutate(forum = factor(paste0("r/", forum), levels = paste0("r/", FORUMS)), date = q_date(quarter),
           tier = factor(TIER_LAB[tier], levels = TIER_LAB))
  if (nrow(d)) {
  p <- ggplot(d, aes(date, mainly_here_share, colour = tier)) + geom_line(linewidth = 1) + geom_point(size = 1.2) +
    facet_wrap(~forum, nrow = 1, scales = "free_x") + x_quarters() +
    scale_y_continuous(labels = percent, limits = c(0, 1)) +
    scale_colour_manual(values = c("#AAAAAA", "#88CCEE", "#1F4E79"), name = NULL) +
    labs(title = "Is the forum its participants' main community?",
         subtitle = "Share of each tier whose posts and comments in the 150 subreddits are mostly (over half) in the forum that quarter",
         x = NULL, y = "Share of the tier", caption = cap(paste(SOURCE, "Quarters with fewer than 100 users in a tier left out."))) +
    theme_memo() + theme(legend.position = "bottom", panel.spacing = unit(16, "pt"), axis.text.x = element_text(size = 7))
  save_fig(p, "X7_main_community", w = 12, h = 5, data = d |> select(-date))
  }
}

# ---- X6 sociograms from the random samples: first and latest full quarter of each forum
for (f in FORUMS) {
  files <- list.files(smp, pattern = sprintf("^%s_[0-9]{4}Q[1-4]_sample_edges\\.csv\\.gz$", f))
  qs <- full_q(sub(sprintf("^%s_([0-9]{4}Q[1-4])_.*$", f), "\\1", files))
  for (q in unique(c(head(qs, 1), tail(qs, 1)))) {
    e <- read.csv(gzfile(file.path(smp, sprintf("%s_%s_sample_edges.csv.gz", f, q))), colClasses = c(user_a = "character", user_b = "character"))
    v <- read.csv(gzfile(file.path(smp, sprintf("%s_%s_sample_nodes.csv.gz", f, q))), colClasses = c(user = "character"))
    if (nrow(e) == 0) next
    g <- graph_from_data_frame(e, directed = FALSE, vertices = v)
    iso <- sum(degree(g) == 0)
    g <- delete_vertices(g, degree(g) == 0)
    set.seed(7847)
    lay <- layout_with_fr(g, weights = E(g)$weight_frac / max(E(g)$weight_frac))
    hd <- home_display(V(g)$home, V(g)$ai_sub, f)
    xy <- data.frame(user = V(g)$name, x = lay[, 1], y = lay[, 2], items = pmax(1, V(g)$items, na.rm = TRUE), tier = V(g)$tier,
                     moderator = V(g)$mod_items > 0, home = factor(hd$label, levels = names(hd$cols)),
                     share = share_band(V(g)$forum_share, vcount(g)))
    el <- igraph::as_data_frame(g, what = "edges")
    seg <- data.frame(x = xy$x[match(el$from, xy$user)], y = xy$y[match(el$from, xy$user)],
                      xend = xy$x[match(el$to, xy$user)], yend = xy$y[match(el$to, xy$user)])
    xy <- xy[order(xy$home == ONLY), ][nrow(xy):1, ]
    for (v in list(list(col = "home", cols = hd$cols, name = sprintf("Most active outside r/%s", f), file = "X6_sociogram",
                        what = "home communities"),
                   list(col = "share", cols = SHARE_COLS, name = sprintf("Activity in r/%s", f), file = "X6b_sociogram_share",
                        what = "is this their main community?"))) {
    p <- ggplot() +
      geom_segment(data = seg, aes(x, y, xend = xend, yend = yend), colour = "grey55", alpha = 0.08, linewidth = 0.2) +
      geom_point(data = xy, aes(x, y, fill = .data[[v$col]], size = items, shape = tier), colour = "white", stroke = 0.25) +
      scale_fill_manual(values = v$cols, labels = function(x) ifelse(x %in% names(HOME_LAB), HOME_LAB[x], x),
                        name = v$name, drop = TRUE) +
      scale_shape_manual(values = c("regular" = 21, "occasional" = 22, "one-off" = 24), labels = TIER_LAB, name = NULL) +
      scale_size(trans = "log10", range = c(0.8, 6), name = "Posts and comments\nin the forum") +
      guides(fill = guide_legend(override.aes = list(shape = 21, size = 4)), shape = guide_legend(override.aes = list(size = 3, fill = "grey50")),
             size = guide_legend(override.aes = list(shape = 21, fill = "grey60"))) +
      labs(title = sprintf("r/%s: a random sample of commenters, %s: %s", f, q, v$what),
           subtitle = sprintf("%d sampled commenters with at least one tie among them (%d without); ties = comments in the same threads", vcount(g), iso),
           caption = cap(paste("Each point is one pseudonymous user; no users are identified.", SOURCE))) +
      theme_void() + theme(legend.position = "right", plot.title = element_text(face = "bold"),
                           plot.subtitle = element_text(colour = "grey30"), plot.caption = element_text(colour = "grey45", hjust = 0, size = 8))
    ggsave(file.path(out, sprintf("%s_%s_%s.png", v$file, f, q)), p, width = 12, height = 9, dpi = 200, bg = "white")
    cat("   ", v$file, "_", f, "_", q, "\n", sep = "")
    }
  }
}
# ---- P1-P3: partisans (with --split-politics only)
if (split_pol) {
  LEAN_COLS <- HOME_COLS[POL_SPLIT]
  if (!is.null(comp)) {
    d <- comp |> filter(!quarter %in% PARTIAL, !is.na(users)) |> group_by(forum, quarter) |>
      mutate(all = sum(users)) |> ungroup() |> filter(home %in% POL_SPLIT) |>
      group_by(forum, quarter, home) |> summarise(users = sum(users), all = first(all), .groups = "drop") |>
      mutate(share = users / all, date = q_date(quarter), home = factor(home, levels = POL_SPLIT),
             forum = factor(paste0("r/", forum), levels = paste0("r/", FORUMS)))
    if (nrow(d)) {
      p <- ggplot(d, aes(date, share, colour = home)) + geom_line(linewidth = 1) + geom_point(size = 1.3) +
        facet_wrap(~forum, nrow = 1, scales = "free_x") + x_quarters() +
        scale_y_continuous(labels = percent, limits = c(0, NA)) + scale_colour_manual(values = LEAN_COLS, name = NULL) +
        labs(title = "Partisans in each forum",
             subtitle = "Share of each forum's commenters whose home community (most active outside the forum) is partisan left, partisan right or non-partisan political subreddits",
             x = NULL, y = "Share of commenters",
             caption = cap(paste(SOURCE, "Partisan left: r/democrats, r/Liberal, r/progressive. Partisan right: r/Conservative, r/Republican. Non-partisan: every other political subreddit (general, ideological incl. r/antiwork and r/Libertarian, debate, cross-partisan Q&A). Cells under 10 users left out."))) +
        theme_memo() + theme(legend.position = "top", panel.spacing = unit(16, "pt"), axis.text.x = element_text(size = 7))
      save_fig(p, "P1_partisans_by_forum", w = 12, h = 5, data = d |> select(-date))
    }
  }
  pa <- rd("politics_activity.csv")
  if (!is.null(pa)) {
    d <- pa |> filter(!quarter %in% PARTIAL) |> group_by(forum, home, quarter) |>
      summarise(items_in_forum = sum(items_in_forum), items_in_politics = sum(items_in_politics), users = sum(users), .groups = "drop") |>
      mutate(forum_share = items_in_forum / (items_in_forum + items_in_politics), date = q_date(quarter),
             home = factor(home, levels = POL_SPLIT), forum = factor(paste0("r/", forum), levels = paste0("r/", FORUMS)))
    if (nrow(d)) {
      p <- ggplot(d, aes(date, forum_share, colour = home)) + geom_hline(yintercept = 0.5, colour = "grey70", linetype = 2) +
        geom_line(linewidth = 1) + geom_point(size = 1.3) + facet_wrap(~forum, nrow = 1, scales = "free_x") + x_quarters() +
        scale_y_continuous(labels = percent, limits = c(0, 1)) + scale_colour_manual(values = LEAN_COLS, name = NULL) +
        labs(title = "Where political users post: the forum or political subreddits?",
             subtitle = "For commenters whose home is political: share of their posts and comments (forum + political subreddits) that are in the forum. Above 50% = more in the forum",
             x = NULL, y = "Share in the forum", caption = cap(SOURCE)) +
        theme_memo() + theme(legend.position = "top", panel.spacing = unit(16, "pt"), axis.text.x = element_text(size = 7))
      save_fig(p, "P2_forum_vs_political_subs", w = 12, h = 5, data = d |> select(-date))
    }
  }
  if (!is.null(mm)) {
    pair <- function(a, b) paste(pmin(a, b), pmax(a, b), sep = " x ")
    d <- mm |> filter(!quarter %in% PARTIAL, version == "all commenters", home_a %in% POL_SPLIT, home_b %in% POL_SPLIT, !is.na(ratio)) |>
      mutate(pair = pair(sub("Politics: ", "", home_a), sub("Politics: ", "", home_b)), date = q_date(quarter),
             forum = factor(paste0("r/", forum), levels = paste0("r/", FORUMS)))
    if (nrow(d)) {
      p <- ggplot(d, aes(date, ratio, colour = pair)) + geom_hline(yintercept = 1, colour = "grey60") +
        geom_line(linewidth = 1) + geom_point(size = 1.3) + facet_wrap(~forum, nrow = 1, scales = "free_x") + x_quarters() +
        scale_y_log10() +
        scale_colour_manual(values = c("left x left" = "#4393C3", "right x right" = "#B2182B", "left x right" = "#7B3294",
                                       "general x left" = "#92C5DE", "general x right" = "#F4A582", "general x general" = "#1F4E79"), name = NULL) +
        labs(title = "Do left and right partisans meet in the same threads?",
             subtitle = "Tie weight between users with each pair of political homes, observed / expected if people met regardless of home (1 = as expected; log scale)",
             x = NULL, y = "Observed / expected", caption = cap(SOURCE)) +
        theme_memo() + theme(legend.position = "top", panel.spacing = unit(16, "pt"), axis.text.x = element_text(size = 7))
      save_fig(p, "P3_left_right_ties", w = 12, h = 5, data = d |> select(forum, quarter, pair, tie_share, expected_share, ratio))
    }
  }
}
# ---- P4: political profile by home community, one forum (--p4-forum, default r/technology), latest full quarter
#      P4b: the same users, which political subreddits they post or comment in, by name
p4f <- if ("--p4-forum" %in% args) args[match("--p4-forum", args) + 1] else "technology"
pr <- rd("political_profile.csv"); ps <- rd("political_subreddits.csv")
focus <- if (split_pol) c(POL_SPLIT, "State and local") else c("Politics", "State and local")
if (!is.null(pr)) {
  PROFILE <- c("Partisan left and right", "Partisan left only", "Partisan right only", "Other political only",
               "No political subreddits")
  PROF_COLS <- setNames(c("#7B3294", "#4393C3", "#B2182B", "#1F4E79", "#DDDDDD"), PROFILE)
  pr <- pr |> filter(tolower(forum) == tolower(p4f))
  lastq <- pr |> filter(!quarter %in% PARTIAL, home %in% focus) |> pull(quarter) |> unique() |> sort() |> tail(1)
  if (length(lastq)) {
    d <- pr |> filter(tier == "all", quarter %in% lastq, home %in% c(focus, "Tech")) |>
      select(forum, quarter, home, users, all_of(paste0(PROFILE, " (share)"))) |>
      pivot_longer(all_of(paste0(PROFILE, " (share)")), names_to = "profile", values_to = "share") |>
      mutate(profile = factor(sub(" \\(share\\)$", "", profile), levels = rev(PROFILE)),
             home = factor(home, levels = rev(intersect(c(focus, "Tech"), unique(home)))))
    if (nrow(d)) {
      p <- ggplot(d, aes(share, home, fill = profile)) + geom_col(width = 0.7) +
        geom_text(data = distinct(d, home, users), aes(x = 1.01, y = home, label = paste0("n = ", comma(users))),
                  inherit.aes = FALSE, hjust = 0, size = 3, colour = "grey35") +
        scale_x_continuous(labels = percent, expand = c(0, 0), limits = c(0, 1.12), breaks = seq(0, 1, 0.25)) +
        scale_fill_manual(values = PROF_COLS, breaks = PROFILE, name = NULL) +
        labs(title = sprintf("Do r/%s commenters whose home is political or local also post in partisan subreddits? %s", p4f, lastq),
             subtitle = "Commenters by home community (most active outside the forum): their posting in partisan subreddits the same quarter. Tech for comparison",
             x = "Share of the forum's commenters with that home", y = NULL,
             caption = cap(paste(SOURCE, "Partisan left: r/democrats, r/Liberal, r/progressive. Partisan right: r/Conservative, r/Republican. Other political: general, ideological, debate, labour and cross-partisan Q&A subreddits. Homes with under 10 users left out."))) +
        theme_memo() + theme(legend.position = "top") + guides(fill = guide_legend(nrow = 1))
      save_fig(p, paste0("P4_political_profile_", p4f), w = 11, h = 4.2, data = d)
    }
    if (!is.null(ps)) {
      homes3 <- head(intersect(c(focus, "Tech"), unique(ps$home[tolower(ps$forum) == tolower(p4f) & ps$quarter == lastq])), 3)
      LEAN3 <- c("Partisan left" = "#4393C3", "Partisan right" = "#B2182B", "Other political" = "#1F4E79")
      d <- ps |> filter(tolower(forum) == tolower(p4f), quarter == lastq, home %in% homes3) |>
        group_by(home) |> slice_max(share, n = 12, with_ties = FALSE) |> ungroup() |>
        mutate(lean = factor(c(left = "Partisan left", right = "Partisan right", other = "Other political")[partisan],
                             levels = names(LEAN3)),
               home_lab = factor(sprintf("Home: %s (n = %s)", home, comma(users)),
                                 levels = unique(sprintf("Home: %s (n = %s)", home, comma(users))[order(match(home, homes3))])),
               key = reorder(paste(home, subreddit, sep = "||"), share))
      if (nrow(d)) {
        p <- ggplot(d, aes(share, key, fill = lean)) + geom_col(width = 0.7) +
          facet_wrap(~home_lab, nrow = 1, scales = "free_y") +
          scale_y_discrete(labels = function(x) paste0("r/", sub("^.*\\|\\|", "", x))) +
          scale_x_continuous(labels = percent, expand = expansion(mult = c(0, 0.05))) +
          scale_fill_manual(values = LEAN3, drop = FALSE, name = NULL) +
          labs(title = sprintf("Which political subreddits r/%s commenters also post in, %s", p4f, lastq),
               subtitle = "Share of the forum's commenters with each home community who posted or commented in each political subreddit that quarter (up to 12 per panel)",
               x = "Share of the group", y = NULL,
               caption = cap(paste(SOURCE, "A user can post in several subreddits, so shares do not add up. Subreddits with under 10 of the group's users left out."))) +
          theme_memo() + theme(legend.position = "top", panel.spacing = unit(18, "pt"))
        save_fig(p, paste0("P4b_political_subreddits_", p4f), w = 13, h = 5.2,
                 data = d |> select(forum, quarter, home, users, subreddit, community_type, partisan, users_there, share))
      }
    }
  }
}
cat("Done:", out, "\n")
