# Drawing texts by the cells of config/allocation_full_run_20261206.csv: shared by 20_hand_sample.R (the hand-coding samples) and
# Provenance: COMM_5500_Project-Analysis scripts/sampling.R (commit cfa247e), brought here on 11 Dec 2026. Unchanged apart from
# paths (one working folder, work_root, in place of source_root), script numbers and file names.
# 23_full_classification.R (the full LLM sample). Source helpers.R first (PERIODS, half_of, clean_text, ...).
#
# Candidates of a cell: the measurement half (half_of = 1) of the cell's subreddit(s), kind(s) and months, from each
# subreddit's series_start; keyword matches only outside whole AI communities and in category cells; known bot ids
# and any ids to skip left out. Drawn in random (seeded) order, keeping texts that pass the topic model's rules:
# no bot text, at least MIN_WORDS words once cleaned, no duplicate of a text already drawn.

# subs: config/subreddits.csv (included rows, with key = norm_sub(subreddit)); alloc: the allocation (for the focal tier)
make_sampler <- function(texts_dir, subs, alloc, bot_ids = character(), skip_ids = character()) {
  if (!"series_start" %in% names(subs)) subs$series_start <- ""
  focal_keys <- norm_sub(unique(alloc$subreddit[alloc$tier == "focal"]))
  cand_cache <- new.env()

  # id, month and flags of one subreddit's file (no text), with the filters that need no text; kept for reuse
  candidates <- function(key, kind, keywords_only) {
    ck <- paste(key, kind, keywords_only)
    if (!is.null(cand_cache[[ck]])) return(cand_cache[[ck]])
    f <- file.path(texts_dir, paste0(key, "_", kind, ".parquet"))
    if (!file.exists(f)) { cand_cache[[ck]] <- tibble(); return(tibble()) }
    row <- subs[subs$key == key, ][1, ]
    first <- max(PERIODS$first[1], if (!is.na(row$series_start) && nzchar(row$series_start)) row$series_start else "")
    x <- read_parquet(f, col_select = c("id", "month", "ai"), as_data_frame = FALSE)
    if (keywords_only) x <- x |> filter(ai)
    x <- x |> filter(month >= first, month <= PERIODS$last[nrow(PERIODS)]) |> select(id, month) |> collect()
    if (length(bot_ids)) x <- x[!x$id %in% bot_ids, ]
    if (length(skip_ids)) x <- x[!x$id %in% skip_ids, ]
    x <- x[half_of(x$id) == 1L, ]                                  # the measurement half only
    x$key <- key; x$kind <- kind
    cand_cache[[ck]] <- x
    x
  }

  # The candidates of one allocation cell
  cell_candidates <- function(cell) {
    kinds <- switch(cell$kind, posts = "submissions", comments = "comments", c("submissions", "comments"))
    if (cell$tier == "focal") {
      key <- norm_sub(cell$subreddit)
      cat_ <- subs$category[subs$key == key][1]
      keys <- key
      kw <- scope_of(texts_dir, key, cat_) == "keywords"
    } else {                                                       # a category: keyword matches only
      keys <- subs$key[subs$category == cell$group & subs$key != "mentalhealth"]
      # as the allocation was built: "(all in the category)" (17 --category-with-focal) draws from every subreddit
      # in the category, the focal ones included; "(rest of the category)" from those outside the focal tier only
      if (!identical(cell$subreddit, "(all in the category)")) keys <- setdiff(keys, focal_keys)
      kw <- TRUE
    }
    x <- bind_rows(lapply(keys, function(k) bind_rows(lapply(kinds, function(kd) candidates(k, kd, kw)))))
    if (!nrow(x)) return(x)
    in_cell <- if (cell$cell_unit == "quarter") quarter_of(x$month) == cell$cell else period_of(x$month) == cell$cell
    x[in_cell %in% TRUE, ]
  }

  # Read the texts of some candidates (only those rows, streamed from the file)
  read_texts <- function(cand) {
    bind_rows(lapply(split(cand, paste(cand$key, cand$kind)), function(g) {
      f <- file.path(texts_dir, paste0(g$key[1], "_", g$kind[1], ".parquet"))
      open_dataset(f) |> filter(id %in% g$id) |> select(id, text) |> collect()
    }))
  }

  list(cell_candidates = cell_candidates, read_texts = read_texts)
}

# Draw cells$wanted texts from each cell (cells: allocation rows with a wanted column). Texts are read in chunks of
# chunk_factor x wanted candidates until enough pass. Returns list(drawn = the texts with their cell, report = per cell).
draw_cells <- function(cells, sampler, chunk_factor = 25, progress = TRUE) {
  drawn <- list(); seen <- character(); report <- list()
  for (i in seq_len(nrow(cells))) {
    cl <- cells[i, ]
    cand <- sampler$cell_candidates(cl)
    got <- tibble()
    if (nrow(cand)) {
      cand <- cand[sample.int(nrow(cand)), ]                       # random order (seeded)
      pos <- 0
      while (nrow(got) < cl$wanted && pos < nrow(cand)) {        # check texts in random order until enough pass
        chunk <- cand[(pos + 1):min(pos + chunk_factor * cl$wanted, nrow(cand)), ]
        pos <- pos + nrow(chunk)
        tx <- sampler$read_texts(chunk)
        chunk <- inner_join(chunk, tx, by = "id")                  # keeps the random order of chunk
        chunk <- chunk[!grepl(BOT_TEXT_RE, chunk$text, perl = TRUE), ]
        chunk$clean <- clean_text(chunk$text)
        chunk <- chunk[n_words(chunk$clean) >= MIN_WORDS & !chunk$clean %in% seen, ]
        chunk <- chunk[!duplicated(chunk$clean), ]
        take <- head(chunk, cl$wanted - nrow(got))
        seen <- c(seen, take$clean)
        got <- bind_rows(got, take)
      }
    }
    report[[i]] <- tibble(tier = cl$tier, group = cl$group, subreddit = cl$subreddit, kind = cl$kind,
                          cell_unit = cl$cell_unit, cell = cl$cell, N = cl$N, allocation = cl$alloc_n,
                          wanted = cl$wanted, candidates_measurement_half = nrow(cand), drawn = nrow(got))
    if (nrow(got)) drawn[[length(drawn) + 1]] <- got |> mutate(tier = cl$tier, group = cl$group, cell_unit = cl$cell_unit,
                                                               cell = cl$cell, allocation_kind = cl$kind)
    if (progress) cat(".")
  }
  if (progress) cat("\n")
  list(drawn = bind_rows(drawn), report = bind_rows(report))
}

# The drawn texts as the model sees them: in random order, posts split into title and body, cleaned
shape_sample <- function(drawn, subs, row_start = 0) {
  subs_by_key <- setNames(subs$subreddit, subs$key)
  cats_by_key <- setNames(subs$category, subs$key)
  sample <- drawn[sample.int(nrow(drawn)), ]                     # coding order: random, not grouped by cell
  post <- sample$kind == "submissions"
  parts <- split_post(sample$text)
  sample |>
    transmute(row = row_start + seq_len(n()), id, subreddit = unname(subs_by_key[key]), category = unname(cats_by_key[key]),
              tier, group, kind = ifelse(post, "post", "comment"), period = period_of(month), cell, month,
              title = ifelse(post, clean_text(parts$title), NA_character_),
              text = ifelse(post, clean_text(parts$body), clean_text(text)),
              words = n_words(clean), cell_unit, allocation_kind)
}
