# =============================================================================
# 10 - Centrality and key actors in the thread co-participation networks
#
#   Rscript scripts/10_key_actors.R                                    # every forum and quarter from 03
#   Rscript scripts/10_key_actors.R --forums antiai --quarters 2025Q4,2026Q3
#   Rscript scripts/10_key_actors.R --config config/paths.yaml --max-nodes 3000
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
#   <outputs_root>/networks/figures/key_actors_<forum>_<quarter>.png   for each forum's last full quarter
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

for (j in seq_len(nrow(jobs))) {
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

sm <- do.call(rbind, lapply(summ, function(x) { for (c in setdiff(names(summ[[which.max(sapply(summ, length))]]), names(x))) x[[c]] <- NA; x }))
write.csv(sm, file.path(out_dir, "key_actors_summary.csv"), row.names = FALSE)
if (length(profs)) write.csv(do.call(rbind, profs), file.path(out_dir, "key_actor_profiles.csv"), row.names = FALSE)

# Figure: eigenvector vs betweenness with the regression line, each forum's last full quarter (no labels)
for (f in unique(jobs$forum)) {
  qs <- sort(unique(jobs$quarter[jobs$forum == f & file.exists(file.path(ka_dir, paste0(jobs$forum, "_", jobs$quarter, ".csv")))]))
  if (end_partial) qs <- setdiff(qs, end_q)
  q <- if (last_full != "") last_full else tail(qs, 1)
  kf <- file.path(ka_dir, paste0(f, "_", q, ".csv"))
  if (length(q) == 0 || !file.exists(kf)) next
  k <- read.csv(kf)
  fit <- lm(eig ~ bet, data = k)
  p <- ggplot(k, aes(bet, eig, colour = res, size = abs(res))) +
    geom_point(alpha = 0.6) +
    geom_abline(intercept = coef(fit)[1], slope = coef(fit)[2], colour = "red", linewidth = 1.2, alpha = 0.3) +
    geom_point(data = k[k$moderator, ], shape = 21, colour = "black", fill = NA, size = 3, stroke = 0.6) +
    scale_colour_gradient2(low = "darkorange", mid = "grey70", high = "steelblue") +
    scale_size(range = c(0.4, 3.5)) +
    labs(x = "Betweenness centrality (scaled, max = 1)", y = "Eigenvector centrality (fractional weights)",
         title = sprintf("Key actors: r/%s thread co-participation, %s", f, q),
         subtitle = "Largest component of regulars. Blue = more EC than betweenness predicts; orange = less (brokers). Circled = moderators",
         caption = "Each point is one pseudonymous user; no users are identified.") +
    theme_minimal() + theme(legend.position = "none")
  ggsave(file.path(fig_dir, sprintf("key_actors_%s_%s.png", f, q)), p, width = 10, height = 7, dpi = 150)
}
cat("Done:", out_dir, "\n")
