# =============================================================================
# 10 - Centrality and key actors in the thread co-participation networks
#
#   Rscript scripts/10_key_actors.R                                    # every forum and quarter from 03
#   Rscript scripts/10_key_actors.R --forums antiai --quarters 2025Q4,2026Q3
#   Rscript scripts/10_key_actors.R --config config/paths.yaml --max-nodes 3000
#   Rscript scripts/10_key_actors.R --figures-only        # redraw the figures and sociograms only (after 12, say)
#   Rscript scripts/10_key_actors.R --figures-only --home-set politics   # after 12 --split-politics: the home-community
#                                                         sociogram with Politics split by lean (sociogram_lean_*.png)
#   In RStudio, options go in before source():
#     commandArgs <- function(trailingOnly = TRUE) c("--figures-only"); source("scripts/10_key_actors.R"); rm(commandArgs)
#
# Run 03_networks.py first. Adapted from EDUC 7847 (05_centrality_D3.R, 06_key_actors_D4.R):
#   - one undirected graph per forum and quarter: regulars, linked when they commented in at least
#     --min-shared threads together (03's default 2); weight = fractional thread weight (sum of 1/(n-1))
#   - LARGEST COMPONENT only (outside it betweenness and eigenvector are ~0, and zero-zero points would sit on
#     the intercept and look like key actors)
#   - if the largest component has more than --max-nodes users, the graph is cut to the --max-nodes most active
#     regulars (items in the quarter) and the largest component recomputed, because exact betweenness is slow
#     on big dense graphs; recorded as core_only in the summary
#   - degree, strength (fractional weights), betweenness (unweighted: igraph reads weights as distances),
#     eigenvector (fractional weights; unweighted as a check)
#   - key actor analysis as in class: eigenvector regressed on betweenness (scaled to max = 1). Positive residual
#     = more eigenvector centrality than betweenness predicts (central among the central, "the merely active");
#     negative = less (brokers: linking otherwise separate parts of the conversation)
#   - moderators (any item as moderator in the quarter) flagged
#
# Outputs
#   <work_root>/networks/key_actors/<forum>_<quarter>.csv   every node, pseudonymous (stays on the laptop)
#   <outputs_root>/networks/key_actors_summary.csv           per forum and quarter (no IDs)
#   <outputs_root>/networks/key_actor_profiles.csv           anonymized profiles of the top actors (no IDs;
#                                                            activity counts rounded to 2 significant figures)
#   <outputs_root>/networks/figures/key_actors_<forum>_<quarter>.png   for each forum's last full quarter, plus
#                                                            sociograms (by role; by home community after 12)
#
# Packages: install.packages(c("igraph", "ggplot2", "yaml"))
# =============================================================================

suppressPackageStartupMessages({ library(igraph); library(ggplot2); library(yaml) })

args <- commandArgs(trailingOnly = TRUE)
opt <- function(name, default) {
  i <- match(paste0("--", name), args)
  if (is.na(i)) default else args[i + 1]
}
cfg_path  <- opt("config", "config/paths.yaml")
forums    <- strsplit(opt("forums", "antiai,technology,accelerate"), ",")[[1]]
quarters  <- opt("quarters", "")
max_nodes <- as.integer(opt("max-nodes", "3000"))
min_nodes <- as.integer(opt("min-nodes", "30"))
top_n     <- as.integer(opt("top", "10"))
last_full <- opt("figure-quarter", "")      # default: each forum's last full quarter
end_month <- opt("end", "2026-10")

paths   <- yaml::read_yaml(cfg_path)
work    <- paths$work_root
outs    <- if (is.null(paths$outputs_root)) "outputs" else paths$outputs_root
co_dir  <- file.path(work, "networks", "coparticipation")
ka_dir  <- file.path(work, "networks", "key_actors")
out_dir <- file.path(outs, "networks")
fig_dir <- file.path(out_dir, "figures")
for (d in c(ka_dir, fig_dir)) dir.create(d, recursive = TRUE, showWarnings = FALSE)
if (!dir.exists(co_dir)) stop("No co-participation networks in ", co_dir, ": run 03_networks.py first")

files <- list.files(co_dir, pattern = "_edges\\.csv\\.gz$")
stem  <- sub("_edges\\.csv\\.gz$", "", files)
jobs  <- data.frame(forum = sub("_[0-9]{4}Q[1-4]$", "", stem), quarter = sub("^.*_", "", stem), stem = stem)
jobs  <- jobs[jobs$forum %in% tolower(forums), ]
if (quarters != "") jobs <- jobs[jobs$quarter %in% strsplit(quarters, ",")[[1]], ]
jobs  <- jobs[order(jobs$forum, jobs$quarter), ]
# the window's last quarter is partial unless it ends in Mar, Jun, Sep or Dec
end_q <- paste0(substr(end_month, 1, 4), "Q", (as.integer(substr(end_month, 6, 7)) - 1) %/% 3 + 1)
end_partial <- !(substr(end_month, 6, 7) %in% c("03", "06", "09", "12"))
cat(nrow(jobs), "networks\n")

sig2 <- function(x) signif(x, 2)
summ <- list(); profs <- list()

figures_only <- "--figures-only" %in% args       # redraw figures from the last run's per-node files; no recompute
for (j in if (figures_only) integer(0) else seq_len(nrow(jobs))) {
  f <- jobs$forum[j]; q <- jobs$quarter[j]; t0 <- Sys.time()
  edges <- read.csv(gzfile(file.path(co_dir, paste0(jobs$stem[j], "_edges.csv.gz"))), colClasses = c(user_a = "character", user_b = "character"))
  nodes <- read.csv(gzfile(file.path(co_dir, paste0(jobs$stem[j], "_nodes.csv.gz"))), colClasses = c(user = "character"))
  row <- data.frame(forum = f, quarter = q, regulars = nrow(nodes), edges = nrow(edges))
  if (nrow(edges) == 0) { summ[[j]] <- row; next }
  g <- graph_from_data_frame(edges, directed = FALSE, vertices = nodes)
  E(g)$weight <- E(g)$weight_frac
  comp <- components(g)
  row$components <- comp$no
  lc <- induced_subgraph(g, comp$membership == which.max(comp$csize))
  core_only <- FALSE
  if (vcount(lc) > max_nodes) {
    keep <- order(-V(lc)$items)[seq_len(max_nodes)]
    lc <- induced_subgraph(lc, keep)
    c2 <- components(lc)
    lc <- induced_subgraph(lc, c2$membership == which.max(c2$csize))
    core_only <- TRUE
  }
  row$lc_nodes <- vcount(lc); row$lc_edges <- ecount(lc); row$core_only <- core_only
  row$lc_share_of_regulars <- round(vcount(lc) / nrow(nodes), 4)
  if (vcount(lc) < min_nodes) { summ[[j]] <- row; next }

  k <- data.frame(user = V(lc)$name, items = V(lc)$items, posts = V(lc)$posts, comments = V(lc)$comments,
                  months_active = V(lc)$months_active, threads = V(lc)$threads,
                  moderator = V(lc)$mod_items > 0, first_quarter = V(lc)$first_quarter,
                  n_subs = V(lc)$n_subs, n_types = V(lc)$n_types,
                  degree = degree(lc), strength = round(strength(lc), 4),
                  betweenness = betweenness(lc, weights = NA),
                  eig = eigen_centrality(lc)$vector,
                  eig_unweighted = eigen_centrality(lc, weights = NA)$vector)
  k$bet <- k$betweenness / max(max(k$betweenness), 1e-12)
  fit <- lm(eig ~ bet, data = k)
  k$res <- residuals(fit)
  k$type <- ""
  pos <- order(-k$res)[seq_len(min(top_n, nrow(k)))]
  neg <- order(k$res)[seq_len(min(top_n, nrow(k)))]
  k$type[pos] <- "more EC than predicted"
  k$type[neg] <- "broker (less EC than predicted)"
  k$tenure_quarters <- (as.integer(substr(q, 1, 4)) * 4 + as.integer(substr(q, 6, 6))) -
    (as.integer(substr(k$first_quarter, 1, 4)) * 4 + as.integer(substr(k$first_quarter, 6, 6)))
  write.csv(k[order(k$res), ], file.path(ka_dir, paste0(f, "_", q, ".csv")), row.names = FALSE)

  top_by <- function(v) order(-v)[seq_len(min(20, nrow(k)))]
  row$density <- round(edge_density(lc), 6)
  row$transitivity <- round(transitivity(lc, type = "global"), 4)
  row$cor_degree_items <- round(cor(k$degree, k$items, method = "spearman"), 3)
  row$cor_eig_bet <- round(cor(k$eig, k$bet), 3)
  row$slope_eig_on_bet <- round(unname(coef(fit)[2]), 4)
  row$moderators <- sum(k$moderator)
  row$mods_in_top20_degree <- sum(k$moderator[top_by(k$degree)])
  row$mods_in_top20_betweenness <- sum(k$moderator[top_by(k$bet)])
  row$mods_in_top20_eigenvector <- sum(k$moderator[top_by(k$eig)])
  row$top10pct_degree_share_of_items <- round(sum(k$items[k$degree >= quantile(k$degree, 0.9)]) / sum(k$items), 4)
  row$cor_betweenness_posts <- round(cor(k$betweenness, k$posts, method = "spearman"), 3)   # are posters the brokers?
  row$cor_betweenness_comments <- round(cor(k$betweenness, k$comments, method = "spearman"), 3)
  row$brokers_who_posted <- sum(k$posts[neg] > 0)
  row$seconds <- round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1)
  summ[[j]] <- row

  # anonymized profiles: no pseudonyms, counts rounded
  pick <- list("broker (less EC than predicted)" = neg, "more EC than predicted" = pos,
               "top degree" = top_by(k$degree)[seq_len(min(top_n, nrow(k)))],
               "top betweenness" = top_by(k$bet)[seq_len(min(top_n, nrow(k)))])
  for (role in names(pick)) {
    i <- pick[[role]]
    profs[[length(profs) + 1]] <- data.frame(
      forum = f, quarter = q, role = role, rank = seq_along(i),
      items = sig2(k$items[i]), posts = sig2(k$posts[i]), comments = sig2(k$comments[i]),
      months_active = k$months_active[i], threads = sig2(k$threads[i]), degree = sig2(k$degree[i]),
      betweenness_scaled = round(k$bet[i], 3), eigenvector = round(k$eig[i], 3), residual = round(k$res[i], 3),
      tenure_quarters = k$tenure_quarters[i], other_subreddits = k$n_subs[i] - 1,
      community_types = k$n_types[i], moderator = k$moderator[i])
  }
  cat(sprintf("  r/%s %s: %d regulars, largest component %d%s, %.1fs\n", f, q, nrow(nodes), vcount(lc),
              if (core_only) " (core)" else "", row$seconds))
}

if (!figures_only) {
sm <- do.call(rbind, lapply(summ, function(x) { for (c in setdiff(names(summ[[which.max(sapply(summ, length))]]), names(x))) x[[c]] <- NA; x }))
write.csv(sm, file.path(out_dir, "key_actors_summary.csv"), row.names = FALSE)
if (length(profs)) write.csv(do.call(rbind, profs), file.path(out_dir, "key_actor_profiles.csv"), row.names = FALSE)
}

# Figures for each forum's last full quarter (no labels, no IDs):
#   key_actors_<forum>_<q>.png   eigenvector vs betweenness with the regression line; size = posts and comments
#                                (log scale), colour = residual, moderators circled
#   sociogram_<forum>_<q>.png    the network itself: the 10 strongest brokers and 10 most "central among the
#                                central", the 150 users with most ties, and a random sample of other regulars, up to
#                                --sociogram-n (300). Colour = role; size = posts and comments (log); moderators
#                                circled. Edges: the strongest 20% of ties among them, for readability.
#   sociogram_home_<forum>_<q>.png  the same users coloured by home community: the community group where each is
#                                most active outside the forum, naming the counterpart forum and top 3 AI subreddits
#   sociogram_share_<forum>_<q>.png the same users coloured by how much of their posting and commenting in the sample
#                                is in this forum (both need 12_mixing.py first)
ROLE_COLS <- c("broker (less EC than predicted)" = "#E07B39", "more EC than predicted" = "#4477AA", "other" = "#BBBBBB")
source("scripts/home_groups.R")                   # home-community colours and labels, shared with 13
soc_n <- as.integer(opt("sociogram-n", "300"))
home_set <- opt("home-set", "")                  # "politics": homes from 12 --split-politics, lean sociogram only
mix_sub <- if (home_set == "politics") "mixing_politics" else "mixing"

draw_sociogram <- function(g, lay, colour_by, cols, title, subtitle, file, legend_title = NULL) {
  xy <- data.frame(user = V(g)$name, x = lay[, 1], y = lay[, 2], items = V(g)$items, moderator = V(g)$moderator,
                   group = factor(vertex_attr(g, colour_by), levels = names(cols)))
  el <- igraph::as_data_frame(g, what = "edges")      # igraph's, not tibble's (masked when dplyr is loaded)
  el <- el[el$weight_frac >= quantile(el$weight_frac, 0.8), ]
  seg <- data.frame(x = xy$x[match(el$from, xy$user)], y = xy$y[match(el$from, xy$user)],
                    xend = xy$x[match(el$to, xy$user)], yend = xy$y[match(el$to, xy$user)])
  xy <- xy[order(xy$group != "other" & !is.na(xy$group)), ]
  p <- ggplot() +
    geom_segment(data = seg, aes(x, y, xend = xend, yend = yend), colour = "grey55", alpha = 0.12, linewidth = 0.25) +
    geom_point(data = xy, aes(x, y, fill = group, size = items), shape = 21, colour = "white", stroke = 0.3) +
    geom_point(data = xy[xy$moderator, ], aes(x, y), shape = 21, fill = NA, colour = "black", size = 4, stroke = 0.8) +
    scale_fill_manual(values = cols, name = legend_title, drop = TRUE, na.value = "#CCCCCC") +
    scale_size(trans = "log10", range = c(0.8, 7), name = "Posts and comments") +
    guides(fill = guide_legend(override.aes = list(size = 4), order = 1),
           size = guide_legend(override.aes = list(fill = "grey60"), order = 2)) +
    labs(title = title, subtitle = subtitle,
         caption = "Each point is one pseudonymous user; no users are identified. Ties: comments in the same threads (fractional weights); strongest 20% drawn.") +
    theme_void() + theme(legend.position = "right", plot.title = element_text(face = "bold"),
                         plot.subtitle = element_text(colour = "grey30"), plot.caption = element_text(colour = "grey45", hjust = 0))
  ggsave(file, p, width = 11, height = 8.5, dpi = 200, bg = "white")
}

for (f in unique(jobs$forum)) {
  qs <- sort(unique(jobs$quarter[jobs$forum == f & file.exists(file.path(ka_dir, paste0(jobs$forum, "_", jobs$quarter, ".csv")))]))
  if (end_partial) qs <- setdiff(qs, end_q)
  q <- if (last_full != "") last_full else tail(qs, 1)
  kf <- file.path(ka_dir, paste0(f, "_", q, ".csv"))
  if (length(q) == 0 || !file.exists(kf)) next
  k <- read.csv(kf, colClasses = c(user = "character"))
  fit <- lm(eig ~ bet, data = k)
  p <- ggplot(k, aes(bet, eig, colour = res, size = items)) +
    geom_point(alpha = 0.6) +
    geom_abline(intercept = coef(fit)[1], slope = coef(fit)[2], colour = "red", linewidth = 1.2, alpha = 0.3) +
    geom_point(data = k[k$moderator, ], shape = 21, colour = "black", fill = NA, size = 3.5, stroke = 0.7) +
    scale_colour_gradient2(low = "darkorange", mid = "grey75", high = "steelblue", name = "Residual") +
    scale_size(trans = "log10", range = c(0.4, 5), name = "Posts and comments") +
    labs(x = "Betweenness centrality (scaled, max = 1)", y = "Eigenvector centrality (fractional weights)",
         title = sprintf("Key actors: r/%s thread co-participation, %s", f, q),
         subtitle = "Largest component of regulars. Blue = more EC than betweenness predicts; orange = less (brokers). Circled = moderators",
         caption = "Each point is one pseudonymous user; no users are identified.") +
    theme_minimal() + theme(legend.position = "right")
  ggsave(file.path(fig_dir, sprintf("key_actors_%s_%s.png", f, q)), p, width = 10, height = 7, dpi = 150)

  # sociogram
  edges <- read.csv(gzfile(file.path(co_dir, sprintf("%s_%s_edges.csv.gz", f, q))),
                    colClasses = c(user_a = "character", user_b = "character"))
  set.seed(7847)
  keep <- unique(c(k$user[order(k$res)][1:min(10, nrow(k))], k$user[order(-k$res)][1:min(10, nrow(k))],
                   k$user[order(-k$degree)][1:min(150, nrow(k))]))
  rest <- setdiff(k$user, keep)
  keep <- c(keep, sample(rest, min(length(rest), max(0, soc_n - length(keep)))))
  e <- edges[edges$user_a %in% keep & edges$user_b %in% keep, ]
  vk <- k[k$user %in% keep, c("user", "items", "moderator", "type")]
  vk$role <- ifelse(is.na(vk$type) | vk$type == "", "other", vk$type)
  hf <- file.path(work, "networks", mix_sub, sprintf("%s_%s_regulars_home.csv.gz", f, q))
  if (file.exists(hf)) {
    hm <- read.csv(gzfile(hf), colClasses = c(user = "character"))
    m <- match(vk$user, hm$user)
    hd <- home_display(hm$home[m], hm$ai_sub[m], f)
    vk$home <- hd$label
    vk$share <- as.character(share_band(hm$forum_share[m], nrow(vk)))
  }
  g <- graph_from_data_frame(e, directed = FALSE, vertices = vk)
  g <- delete_vertices(g, degree(g) == 0)
  lay <- layout_with_fr(g, weights = E(g)$weight_frac / max(E(g)$weight_frac))
  n_shown <- vcount(g)
  if (home_set == "politics") {
    if (!is.null(vertex_attr(g, "home")))
      draw_sociogram(g, lay, "home", hd$cols,
                     sprintf("r/%s thread co-participation, %s: home communities, politics by lean", f, q),
                     sprintf("Same users and layout as the role sociogram; colour = where each user is most active outside r/%s, with political subreddits split into left, right and general", f),
                     file.path(fig_dir, sprintf("sociogram_lean_%s_%s.png", f, q)), legend_title = sprintf("Most active outside r/%s", f))
    next
  }
  draw_sociogram(g, lay, "role", ROLE_COLS,
                 sprintf("r/%s thread co-participation, %s: who sits where", f, q),
                 sprintf("%d regulars: the 10 strongest brokers and 10 most central-among-the-central, the 150 with most ties, and a random sample of the rest", n_shown),
                 file.path(fig_dir, sprintf("sociogram_%s_%s.png", f, q)))
  if (!is.null(vertex_attr(g, "home"))) {
    draw_sociogram(g, lay, "home", hd$cols,
                   sprintf("r/%s thread co-participation, %s: home communities", f, q),
                   sprintf("Same users and layout; colour = where each user is most active outside r/%s (the counterpart forum and top AI subreddits named)", f),
                   file.path(fig_dir, sprintf("sociogram_home_%s_%s.png", f, q)), legend_title = sprintf("Most active outside r/%s", f))
    draw_sociogram(g, lay, "share", SHARE_COLS,
                   sprintf("r/%s thread co-participation, %s: is this their main community?", f, q),
                   sprintf("Same users and layout; colour = share of each user's posts and comments in the 150 subreddits that are in r/%s", f),
                   file.path(fig_dir, sprintf("sociogram_share_%s_%s.png", f, q)), legend_title = sprintf("Activity in r/%s", f))
  }
}
cat("Done:", out_dir, "\n")
