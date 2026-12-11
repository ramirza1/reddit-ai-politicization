# Shared by 24_audit_full_run.R and 25_results.R: the full run's outputs as analysis tables, the sampling weights, and
# Provenance: COMM_5500_Project-Analysis scripts/full_run_data.R (commit cfa247e), brought here on 11 Dec 2026. Unchanged apart from
# paths (one working folder, work_root, in place of source_root), script numbers and file names.
# weighted estimates with design-based intervals. Needs dplyr, tidyr, readr, arrow, yaml, jsonlite.
#
# The sample (23_full_classification.R, config/allocation_full_run_20261206.csv) has two tiers of cells:
#   focal     17 subreddits x kind (posts, comments) x period or quarter
#   category  10 categories x period, posts and comments together, drawn from every subreddit of the category
# The tiers overlap (a category's N includes its focal subreddits), and a text drawn in a focal cell could not be
# drawn again in its category cell (sampling.R drops repeats), so a category cell under-represents its focal
# subreddits. The analysis therefore uses one combined design, in which every population text belongs to one stratum:
#   focal strata      the focal cells: a focal subreddit's posts or comments, weight N / valid answers
#   remainder strata  per category and period, the texts outside its focal subreddit-kinds: N_rem = the category's N
#                     minus its focal subreddit-kinds' N in that period (a quarter cell's N split over periods by its
#                     texts' months), represented by the category-tier texts from non-focal subreddit-kinds, weight
#                     N_rem / their valid answers
# Category-tier texts from focal subreddit-kinds are left out (in_frame FALSE): their population is the focal strata's.
# Before a subreddit's series_start (config/subreddits.csv: r/antiai 2025-03, r/accelerate 2025-01, ...) it did not
# exist as the community studied: its texts from earlier months are left out, and focal cells that end before it are
# dropped, with their N taken off the category's N too.
# Caveat: category cells drew keyword matches only, while the AI communities' N counts every text, so the AI
# communities outside the five focal ones are represented by their keyword-matched texts.
# Intervals: Taylor linearisation of a weighted mean (a ratio) with these strata, units outside the domain set to
# zero, no finite-population correction (conservative). Shares are means of 0/1 indicators.

BROAD <- c(`AI communities` = "AI communities", Tech = "Tech", `Politics: general` = "Politics",
           `Politics: ideological` = "Politics", `Politics: partisan` = "Politics", `Cross-partisan Q&A` = "Politics",
           `State and local` = "State and local", Environment = "Environment", `Work and creative` = "Work and creative",
           `General (comparator)` = "AskReddit")
BROAD_ORDER <- c("AI communities", "Tech", "Politics", "State and local", "Environment", "Work and creative", "AskReddit")
CATEGORY_ORDER <- c("AI communities", "Tech", "Politics: general", "Politics: ideological", "Politics: partisan",
                    "Cross-partisan Q&A", "State and local", "Environment", "Work and creative", "General (comparator)")
PERIOD_ORDER <- c("before ChatGPT", "Dec 2022-2023", "2024", "2025", "2026 (Jan-Oct)")
CASE_STUDIES <- c("antiai", "accelerate", "technology")
EMOTION_ORDER <- c("anger", "disgust", "fear", "sadness", "disappointment", "joy", "excitement", "optimism", "relief",
                   "amusement", "none")

# The run folder: --run, else <outputs_root>/full_run/<model>_<codebook>[_no_reasoning] from config/full_run.yaml
full_run_dir <- function(repo, outputs_root, run = NULL) {
  if (!is.null(run)) return(run)
  s <- yaml::read_yaml(file.path(repo, "config", "full_run.yaml"))
  file.path(outputs_root, "full_run", paste0(gsub("[^A-Za-z0-9._-]", "_", s$model), "_", s$codebook %||% "v2",
                                             if (!isTRUE(s$reasoning)) "_no_reasoning"))
}
`%||%` <- function(a, b) if (is.null(a) || length(a) == 0) b else a

# Everything the analysis needs, with weights. Returns a list:
#   texts    one row per text: sample columns, the codes, broad, alloc_kind, focal_member, in_frame, stratum (the
#            combined design's), N, n_valid, w (NA when the answer is not valid or the text is out of the frame),
#            text_valence (mean over its targets), valence_ai_technology, valence_ai_companies, quarter
#   design   per category and period: the category's N, its focal subreddit-kinds' N (and the part of it in focal
#            cells with no valid text), the remainder's N, the texts representing it, N_represented (the population
#            less unrepresented parts) and the weights' total, which should equal N_represented
#   targets  one row per text and target (valid answers only), with the text's tier, weight and grouping columns
#   topics   one row per text and topic (idem)
#   cells    cells.csv with n_in_run and n_valid
#   codebook codebook_<v>.csv; info: run_info.json
load_full_run <- function(run_dir, repo, subs_file = file.path(repo, "config", "subreddits.csv")) {
  need <- c("classifications.parquet", "targets.csv", "topics.csv", "cells.csv")
  miss <- need[!file.exists(file.path(run_dir, need))]
  if (length(miss)) stop("Not in ", run_dir, ": ", paste(miss, collapse = ", "))
  info <- if (file.exists(file.path(run_dir, "run_info.json"))) jsonlite::fromJSON(file.path(run_dir, "run_info.json")) else list()
  codebook <- readr::read_csv(file.path(repo, info$codebook %||% "config/codebook_v2.csv"), show_col_types = FALSE)
  cls <- arrow::read_parquet(file.path(run_dir, "classifications.parquet")) |> dplyr::as_tibble()
  cells <- readr::read_csv(file.path(run_dir, "cells.csv"), show_col_types = FALSE)
  tg <- readr::read_csv(file.path(run_dir, "targets.csv"), col_types = readr::cols(id = "c", target = "c", other_name = "c",
                                                                                  valence = "d"))
  tp <- readr::read_csv(file.path(run_dir, "topics.csv"), col_types = readr::cols(.default = "c"))
  for (v in c("valid", "relevant", "seeks_information", "anti_ai_insult", "ok"))
    if (v %in% names(cls)) cls[[v]] <- as.logical(cls[[v]])
  cls <- cls |>
    dplyr::mutate(alloc_kind = ifelse(tier == "category", "posts and comments", paste0(kind, "s")),
                  stratum = paste(tier, group, alloc_kind, cell, sep = " | "),
                  broad = unname(BROAD[category]),
                  quarter = paste0(substr(month, 1, 4), "Q", (as.integer(substr(month, 6, 7)) - 1) %/% 3 + 1))
  cells <- cells |> dplyr::mutate(stratum = paste(tier, group, kind, cell, sep = " | "))
  # Series starts: texts before them are out; focal cells that end before them are out (with their N)
  subs <- readr::read_csv(subs_file, col_types = readr::cols(.default = "c"), na = character())
  start <- setNames(subs$series_start, tolower(subs$subreddit)); start <- start[!is.na(start) & nzchar(start)]
  st_txt <- unname(start[tolower(cls$subreddit)])
  cls$before_start <- !is.na(st_txt) & cls$month < st_txt
  q_last <- function(cell) paste0(substr(cell, 1, 4), "-", sprintf("%02d", as.integer(substr(cell, 6, 6)) * 3))
  q_mid <- function(cell) paste0(substr(cell, 1, 4), "-", sprintf("%02d", as.integer(substr(cell, 6, 6)) * 3 - 1))
  cell_last <- function(unit, cell) { out <- PERIODS$last[match(cell, PERIODS$period)]; q <- unit == "quarter"
                                      out[q] <- q_last(cell[q]); out }
  cell_period <- function(unit, cell) { out <- cell; q <- unit == "quarter"; out[q] <- period_of(q_mid(cell[q])); out }
  st_cell <- unname(start[tolower(cells$group)])
  cells$out_of_window <- cells$tier == "focal" & !is.na(st_cell) & cell_last(cells$cell_unit, cells$cell) < st_cell
  per_cell <- cls |> dplyr::group_by(stratum) |>
    dplyr::summarise(n_in_run = dplyr::n(), n_valid = sum(valid %in% TRUE), .groups = "drop")
  cells <- dplyr::left_join(cells, per_cell, by = "stratum") |>
    dplyr::mutate(dplyr::across(c(n_in_run, n_valid), ~ dplyr::coalesce(.x, 0L)))

  # The combined design (see the top of this file)
  fk <- cells |> dplyr::filter(tier == "focal") |> dplyr::distinct(sub = tolower(group), kind)
  cls$focal_member <- cls$tier == "focal" | paste(tolower(cls$subreddit), paste0(cls$kind, "s")) %in% paste(fk$sub, fk$kind)
  cls$in_frame <- (cls$tier == "focal" | !cls$focal_member) & !cls$before_start
  # focal N by category and period: a period cell's N to its period; a quarter cell's split by its texts' months
  sub_cat <- dplyr::distinct(cls, sub = tolower(subreddit), category)
  fcells_all <- cells |> dplyr::filter(tier == "focal") |> dplyr::mutate(sub = tolower(group)) |>
    dplyr::left_join(sub_cat, by = "sub")
  # a focal subreddit with no text in the run still needs its category: from the config
  fcells_all$category <- dplyr::coalesce(fcells_all$category, subs$category[match(fcells_all$sub, tolower(subs$subreddit))])
  N_out <- fcells_all |> dplyr::filter(out_of_window) |> dplyr::mutate(period = cell_period(cell_unit, cell)) |>
    dplyr::group_by(category, period) |> dplyr::summarise(N_out_of_window = sum(N), .groups = "drop")
  # valid answers in the frame per focal cell (texts before a series start do not count)
  fv <- cls |> dplyr::filter(tier == "focal", in_frame) |> dplyr::group_by(stratum) |>
    dplyr::summarise(n_valid_frame = sum(valid %in% TRUE), .groups = "drop")
  fcells <- dplyr::filter(fcells_all, !out_of_window) |> dplyr::left_join(fv, by = "stratum") |>
    dplyr::mutate(n_valid_frame = dplyr::coalesce(n_valid_frame, 0L))
  shares <- cls |> dplyr::filter(tier == "focal", in_frame) |> dplyr::count(stratum, period) |>
    dplyr::group_by(stratum) |> dplyr::mutate(p = n / sum(n)) |> dplyr::ungroup() |> dplyr::select(-n)
  fN <- fcells |> dplyr::select(stratum, category, cell_unit, cell, N, n_valid = n_valid_frame) |> dplyr::left_join(shares, by = "stratum") |>
    dplyr::mutate(period = dplyr::coalesce(period, cell_period(cell_unit, cell)), p = dplyr::coalesce(p, 1)) |>
    dplyr::group_by(category, period) |>
    dplyr::summarise(N_focal = sum(N * p), N_focal_unrepresented = sum((N * p)[n_valid == 0]), .groups = "drop")
  design <- cells |> dplyr::filter(tier == "category") |> dplyr::select(category = group, period = cell, N_category = N) |>
    dplyr::full_join(fN, by = c("category", "period")) |> dplyr::left_join(N_out, by = c("category", "period")) |>
    dplyr::mutate(N_focal = dplyr::coalesce(N_focal, 0), N_focal_unrepresented = dplyr::coalesce(N_focal_unrepresented, 0),
                  N_out_of_window = dplyr::coalesce(N_out_of_window, 0),
                  N_category = dplyr::coalesce(N_category, N_focal) - N_out_of_window, N_remainder = pmax(0, N_category - N_focal))
  if (any(design$N_category < design$N_focal - 0.5))
    warning("Focal N above the category's N in: ", paste(with(design[design$N_category < design$N_focal - 0.5, ],
                                                            paste(category, period)), collapse = "; "), call. = FALSE)
  rem <- cls |> dplyr::filter(tier == "category", in_frame) |>
    dplyr::group_by(category = group, period = cell) |> dplyr::summarise(rem_texts = dplyr::n(), rem_valid = sum(valid %in% TRUE),
                                                                         .groups = "drop")
  design <- design |> dplyr::left_join(rem, by = c("category", "period")) |>
    dplyr::mutate(dplyr::across(c(rem_texts, rem_valid), ~ dplyr::coalesce(.x, 0L)),
                  remainder_unrepresented = N_remainder > 0 & rem_valid == 0,
                  # what the weights can add up to: the population, less focal cells and a remainder with no valid text
                  N_represented = pmax(N_category, N_focal) - N_focal_unrepresented - ifelse(remainder_unrepresented, N_remainder, 0))
  fstrata <- fcells |> dplyr::select(stratum, N, n_valid = n_valid_frame)
  cls <- cls |> dplyr::left_join(fstrata, by = "stratum") |>
    dplyr::left_join(dplyr::select(design, category, period, N_remainder, rem_valid),
                     by = c("group" = "category", "cell" = "period")) |>
    dplyr::mutate(stratum = ifelse(tier == "category", paste("remainder", group, cell, sep = " | "), stratum),
                  N = ifelse(tier == "category", N_remainder, N), n_valid = ifelse(tier == "category", rem_valid, n_valid),
                  w = ifelse(valid %in% TRUE & in_frame & n_valid > 0, N / n_valid, NA_real_)) |>
    dplyr::select(-N_remainder, -rem_valid)
  design <- design |> dplyr::left_join(
    cls |> dplyr::filter(!is.na(w)) |> dplyr::group_by(category, period) |> dplyr::summarise(weights_total = sum(w), .groups = "drop"),
    by = c("category", "period")) |> dplyr::mutate(weights_total = dplyr::coalesce(weights_total, 0))

  tg_raw <- tg
  # A target listed more than once in a text (other than distinct "other" names): one row, the mean valence
  tg <- tg |> dplyr::group_by(id, target, other_name) |>
    dplyr::summarise(valence = mean(valence), times_listed = dplyr::n(), .groups = "drop")
  tg <- dplyr::semi_join(tg, dplyr::filter(cls, valid %in% TRUE, relevant %in% TRUE), by = "id")
  tv <- tg |> dplyr::group_by(id) |>
    dplyr::summarise(text_valence = if (all(is.na(valence))) NA_real_ else mean(valence, na.rm = TRUE),
                     valence_ai_technology = mean(valence[target == "ai_technology"]) %||% NA_real_,
                     valence_ai_companies = mean(valence[target == "ai_companies"]) %||% NA_real_,
                     n_targets = dplyr::n(), .groups = "drop") |>
    dplyr::mutate(dplyr::across(c(valence_ai_technology, valence_ai_companies), ~ ifelse(is.nan(.x), NA_real_, .x)))
  cls <- cls |> dplyr::left_join(tv, by = "id") |>
    dplyr::mutate(n_targets = ifelse(relevant %in% TRUE & valid %in% TRUE, dplyr::coalesce(n_targets, 0L), NA_integer_))
  keep <- c("id", "tier", "in_frame", "stratum", "w", "subreddit", "category", "broad", "kind", "period", "quarter")
  tp <- dplyr::semi_join(tp, dplyr::filter(cls, valid %in% TRUE, relevant %in% TRUE), by = "id") |>
    dplyr::left_join(cls[keep], by = "id")
  tg <- tg |> dplyr::left_join(cls[c(keep, "arousal")], by = "id")
  list(texts = cls, targets = tg, targets_raw = tg_raw, topics = tp, cells = cells, design = design, codebook = codebook, info = info)
}

# Weighted mean of y over a domain, with a design-based standard error and 95% interval.
#   y: numeric (NA outside the domain or missing); w: weights (NA out of the frame); stratum. Over the whole frame.
west1 <- function(y, w, stratum) {
  dom <- !is.na(y) & !is.na(w)
  n <- sum(dom)
  if (n == 0) return(c(est = NA_real_, se = NA_real_, lo = NA_real_, hi = NA_real_, n = 0))
  W <- sum(w[dom]); R <- sum(w[dom] * y[dom]) / W
  z <- numeric(length(y)); z[dom] <- w[dom] * (y[dom] - R) / W
  inframe <- !is.na(w)
  zf <- z[inframe]; sf <- stratum[inframe]
  zbar <- ave(zf, sf, FUN = mean)
  ss <- tapply((zf - zbar)^2, sf, sum)
  nh <- tapply(zf, sf, length)
  v <- sum(ifelse(nh > 1, nh / (nh - 1) * ss, 0))
  se <- sqrt(v)
  c(est = R, se = se, lo = R - 1.96 * se, hi = R + 1.96 * se, n = n)
}

# west1 for each group of `by` (columns of d), and for each column in ys. d: the tier frame (one row per text,
# weights NA where not valid). domain: a logical vector over d's rows (e.g. AI-relevant). Returns a long tibble:
# by columns, measure, est, se, lo, hi, n (texts in the domain and group).
west <- function(d, ys, by = character(), domain = rep(TRUE, nrow(d))) {
  groups <- if (length(by)) unique(d[by]) else tibble::tibble(.all = 1)
  out <- list()
  for (g in seq_len(nrow(groups))) {
    in_g <- if (length(by)) Reduce(`&`, lapply(by, function(b) d[[b]] %in% groups[[b]][g])) else rep(TRUE, nrow(d))
    for (yc in ys) {
      y <- as.numeric(d[[yc]]); y[!(in_g & domain)] <- NA
      e <- west1(y, d$w, d$stratum)
      out[[length(out) + 1]] <- tibble::tibble(!!!as.list(groups[g, by, drop = FALSE]), measure = yc,
                                               est = e[["est"]], se = e[["se"]], lo = e[["lo"]], hi = e[["hi"]],
                                               n = as.integer(e[["n"]]))
    }
  }
  dplyr::bind_rows(out)
}

# One 0/1 column per code for a "a; b; c" list column (e.g. topics), named prefix_code
indicator_cols <- function(x, codes, prefix) {
  parts <- strsplit(ifelse(is.na(x), "", x), ";\\s*")
  m <- vapply(codes, function(cd) vapply(parts, function(p) as.numeric(cd %in% p), 0), numeric(length(x)))
  m <- matrix(m, nrow = length(x), dimnames = list(NULL, paste0(prefix, codes)))
  tibble::as_tibble(m)
}
