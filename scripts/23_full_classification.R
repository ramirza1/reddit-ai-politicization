# 23_full_classification.R: code the full LLM sample with the chosen model, through the providers' batch APIs.
# Provenance: COMM_5500_Project-Analysis scripts/07_full_classification.R (commit cfa247e), brought here on 11 Dec 2026. Unchanged apart from
# paths (one working folder, work_root, in place of source_root), script numbers and file names.
#
#   Rscript scripts/23_full_classification.R --dry-run        # draw the sample, show the cost, send nothing
#   Rscript scripts/23_full_classification.R                  # pilot batch, then the rest; waits and collects
#   Rscript scripts/23_full_classification.R --no-wait        # submit what it can, then stop (run again to go on)
#   Rscript scripts/23_full_classification.R --status         # where each batch stands; collects finished ones
#   Rscript scripts/23_full_classification.R --retry-failed   # texts without a valid answer, in new batches
#
# Settings: config/full_run.yaml (model: a model of config/llm_models.csv; codebook: v2; reasoning: false; cap:
# 1000; seed), each overridable here (--model, --codebook, --reasoning yes|no, --cap, --seed). The request is the
# one model selection tested (scripts/llm.R): the codebook's prompt and schema, without the reasoning fields when
# reasoning is false (docs/llm/LLM_Prompt_<v>_no_reasoning.md: fewer output tokens), the text as JSON with its
# subreddit. Sent through the batch APIs (scripts/batch.R: half the standard price, results within 24 hours; Gemini
# through its native batch API).
#
# 1. The sample: config/allocation_full_run_20261206.csv at the chosen cap (n_cap1000: 158,348 texts), every cell's allocation drawn
#    as for the hand-coding samples (scripts/sampling.R: the measurement half, the subreddit's scope, months,
#    series start, no bots or templates, cleaned, 20 words or more, no duplicates; seeded). Saved once
#    (sample.parquet, cells.csv), so a rerun codes the same texts. --sample <csv or parquet> uses a sample made
#    elsewhere instead (columns id, subreddit, kind, title, text).
# 2. Batches: a pilot of --pilot texts (default 100) goes first; the rest are sent only if at least --min-valid
#    (default 0.95) of the pilot's answers are valid, so a request the API rejects or a schema it misreads costs
#    a hundred texts, not the run. Then batches of --batch-size texts (default 2,000), up to --max-active at a time
#    (default 10); a batch the provider refuses (a queue or quota limit) is tried again at the next check.
# 3. Checks every --poll minutes (default 10) until every batch is collected. Batches run on the provider's side:
#    if the computer sleeps or the script is stopped, run it again and it picks up where it was (state.json).
# 4. Collected answers are parsed and checked against the codebook (valid JSON, known codes, valence -1 to 1,
#    arousal 0 to 100, emotion targets among the targets) as each batch comes in.
#
# Writes <outputs_root>/full_run/<model>_<codebook>[_no_reasoning]/ (Git ignores outputs/):
#   sample.parquet, cells.csv, sample_info.json   the texts drawn, and per cell how many were wanted and drawn
#   chunks.csv, state.json                        which text is in which batch; each batch's provider id and status
#   responses/<chunk>.jsonl                       the provider's results as downloaded (no Reddit text in them)
#   classifications.parquet / .csv                one row per text: sample columns, relevant, topics, targets,
#                                                 emotion, emotion targets, arousal, flags, valid, problems, tokens
#   targets.csv                                   one row per text and target: target, other_name, valence
#   topics.csv                                    one row per text and topic
#   run_info.json                                 settings, prompt version, counts, tokens and cost at batch prices
#
# Packages: install.packages(c("arrow", "dplyr", "readr", "tidyr", "jsonlite", "httr2", "curl", "yaml", "openssl"))

suppressPackageStartupMessages({
  library(arrow); library(dplyr); library(readr); library(tidyr); library(jsonlite); library(httr2)
})

args <- commandArgs(trailingOnly = TRUE)
opt <- function(name, default = NULL) { i <- which(args == paste0("--", name)); if (length(i)) args[i + 1] else default }
flag <- function(name) paste0("--", name) %in% args

source_helpers <- function() {
  f <- sub("--file=", "", grep("--file=", commandArgs(FALSE), value = TRUE))
  here <- if (length(f)) dirname(f[1]) else if (file.exists("scripts/helpers.R")) "scripts" else "."
  for (s in c("helpers.R", "sampling.R", "llm.R", "batch.R")) source(file.path(here, s))
}
source_helpers()
repo <- find_repo("23_full_classification.R")
cfg <- yaml::read_yaml(opt("config", file.path(repo, "config", "paths.yaml")))
outputs_root <- if (!is.null(cfg$outputs_root)) cfg$outputs_root else file.path(repo, "outputs")

run_cfg <- yaml::read_yaml(opt("settings", file.path(repo, "config", "full_run.yaml")))
model_name <- opt("model", run_cfg$model)
codebook_version <- opt("codebook", run_cfg$codebook %||% "v2")
reasoning <- tolower(opt("reasoning", if (isTRUE(run_cfg$reasoning)) "yes" else "no")) %in% c("yes", "true")
cap <- opt("cap", as.character(run_cfg$cap %||% 1000))
seed <- as.integer(opt("seed", as.character(run_cfg$seed %||% 20261206)))
pilot_n <- as.integer(opt("pilot", "100"))
min_valid <- as.numeric(opt("min-valid", "0.95"))
batch_size <- as.integer(opt("batch-size", "2000"))
max_active <- as.integer(opt("max-active", "10"))
poll_min <- as.numeric(opt("poll", "10"))
if (is.null(model_name) || !nzchar(model_name)) stop("Set model in config/full_run.yaml (or --model)")

models <- read_csv(opt("models", file.path(repo, "config", "llm_models.csv")), col_types = cols(.default = "c"),
                   na = character())
m <- models[models$model == model_name, ]
if (nrow(m) != 1) stop("Model ", model_name, " is not in config/llm_models.csv")
m <- as.list(m[1, ])
for (k in c("input_per_m", "output_per_m", "batch_input_per_m", "batch_output_per_m")) m[[k]] <- as.numeric(m[[k]])

spec <- load_coding_spec(repo, codebook_version, reasoning = reasoning)     # scripts/llm.R
client <- make_llm_client(repo, spec)
bc <- make_batch_client(repo, spec, client)                                 # scripts/batch.R
codebook <- read_csv(file.path(repo, spec$codebook_file), show_col_types = FALSE)
codes <- function(f) codebook$code[codebook$field == f]

run_name <- paste0(gsub("[^A-Za-z0-9._-]", "_", model_name), "_", codebook_version, if (!reasoning) "_no_reasoning")
run_dir <- file.path(outputs_root, "full_run", run_name)
dir.create(file.path(run_dir, "responses"), recursive = TRUE, showWarnings = FALSE)
state_file <- file.path(run_dir, "state.json")
cat(sprintf("Full run: %s (%s), codebook %s%s, prompt version %s\n-> %s\n", model_name, m$provider, codebook_version,
            if (reasoning) " with reasoning" else " without reasoning", spec$prompt_version, run_dir))

# --------------------------------------------------------------------------- 1. the sample

sample_file <- file.path(run_dir, "sample.parquet")
if (file.exists(sample_file)) {
  sample <- read_parquet(sample_file)
  cat(sprintf("Sample: %s texts (saved; delete sample.parquet to draw again)\n", format(nrow(sample), big.mark = ",")))
} else if (!is.null(opt("sample"))) {
  sp <- opt("sample")
  sample <- if (grepl("\\.parquet$", sp)) read_parquet(sp) else read_csv(sp, col_types = cols(.default = "c"), na = c("", "NA"))
  miss <- setdiff(c("id", "subreddit", "kind", "title", "text"), names(sample))
  if (length(miss)) stop("--sample lacks column(s): ", paste(miss, collapse = ", "))
  if (anyDuplicated(sample$id)) stop("--sample has duplicate ids")
  write_parquet(sample, sample_file)
  cat(sprintf("Sample: %s texts from %s\n", format(nrow(sample), big.mark = ","), sp))
} else {
  texts_dir <- file.path(cfg$work_root, "ai_texts")
  if (!dir.exists(texts_dir)) stop("Not found: ", texts_dir, " (run 05_ai_texts.py, or check work_root)")
  alloc <- read_csv(opt("allocation", file.path(repo, "config", "allocation_full_run_20261206.csv")), show_col_types = FALSE)
  ncol_ <- paste0("n_cap", cap)
  if (!ncol_ %in% names(alloc)) stop("No column ", ncol_, " in allocation.csv")
  alloc <- alloc |> mutate(order = row_number(), alloc_n = .data[[ncol_]], wanted = as.integer(.data[[ncol_]]))
  subs <- read_csv(file.path(repo, "config", "subreddits.csv"), col_types = cols(.default = "c"), na = character()) |>
    filter(tolower(include) == "yes") |> mutate(key = norm_sub(subreddit))
  cells <- filter(alloc, wanted > 0)
  cat(sprintf("Drawing the sample: %s texts over %d cells (cap %s allocation); this reads every cell's texts\n",
              format(sum(cells$wanted), big.mark = ","), nrow(cells), cap))
  set.seed(seed)
  d <- draw_cells(cells, make_sampler(texts_dir, subs, alloc, read_bot_ids(cfg$work_root)))
  if (!nrow(d$drawn)) stop("No texts drawn: check work_root and the allocation")
  sample <- shape_sample(d$drawn, subs)
  write_parquet(sample, sample_file)
  write_csv(d$report, file.path(run_dir, "cells.csv"))
  write_json(list(drawn = format(Sys.time(), "%Y-%m-%dT%H:%M:%S"), n_wanted = sum(cells$wanted), n_drawn = nrow(sample),
                  cap = as.integer(cap), seed = seed, half = "measurement (1)", min_words = MIN_WORDS,
                  cells_short = sum(d$report$drawn < d$report$wanted),
                  by_tier = as.list(table(sample$tier)), by_kind = as.list(table(sample$kind))),
             file.path(run_dir, "sample_info.json"), auto_unbox = TRUE, pretty = TRUE)
  cat(sprintf("Sample: %s texts drawn (%s wanted); %d cell(s) short: see cells.csv\n", format(nrow(sample), big.mark = ","),
              format(sum(cells$wanted), big.mark = ","), sum(d$report$drawn < d$report$wanted)))
}
sample$title[!is.na(sample$title) & !nzchar(sample$title)] <- NA

# --------------------------------------------------------------------------- 2. batches and their state

chunks_file <- file.path(run_dir, "chunks.csv")
state <- if (file.exists(state_file)) fromJSON(state_file, simplifyVector = FALSE) else NULL
if (!is.null(state) && !identical(state$prompt_version, spec$prompt_version))
  stop("This run folder was started with prompt version ", state$prompt_version, ", not ", spec$prompt_version,
       ": the prompt or schema changed. Use another folder (move this one) to start afresh.")
if (is.null(state)) {
  ids <- sample$id
  pilot_ids <- head(ids, pilot_n)
  rest <- setdiff(ids, pilot_ids)
  ch <- tibble(id = c(pilot_ids, rest),
               chunk = c(rep("pilot", length(pilot_ids)),
                         sprintf("b%03d", ceiling(seq_along(rest) / batch_size))))
  write_csv(ch, chunks_file)
  state <- list(model = model_name, provider = m$provider, api_model = m$api_model, codebook = codebook_version,
                reasoning = reasoning, prompt_version = spec$prompt_version, created = format(Sys.time(), "%Y-%m-%dT%H:%M:%S"),
                pilot_passed = pilot_n == 0,
                chunks = lapply(unique(ch$chunk), function(k) list(chunk = k, n = sum(ch$chunk == k), status = "pending")))
}
chunks <- read_csv(chunks_file, col_types = cols(.default = "c"))
save_state <- function() write_json(state, state_file, auto_unbox = TRUE, pretty = TRUE, null = "null")
save_state()
chunk_status <- function() vapply(state$chunks, function(k) k$status, "")
set_chunk <- function(i, ...) { for (nm in names(list(...))) state$chunks[[i]][[nm]] <<- list(...)[[nm]]; save_state() }

# Cost, roughly: the prompt and text at about 4 characters a token, the answer at about 150 tokens without
# reasoning (600 with), at batch prices
est_in <- (nchar(spec$prompt) + nchar(sample$text) + coalesce(nchar(sample$title), 0L) + 80) / 4
est_cost <- (sum(est_in) * m$batch_input_per_m + nrow(sample) * (if (reasoning) 600 else 150) * m$batch_output_per_m) / 1e6
cat(sprintf("Cost estimate for %s texts at batch prices: about $%.0f (input $%.2f, output $%.2f per million tokens)\n",
            format(nrow(sample), big.mark = ","), est_cost, m$batch_input_per_m, m$batch_output_per_m))

# --------------------------------------------------------------------------- 3. parse and check the answers

topic_codes <- codes("topic"); target_codes <- codes("target"); emotion_codes <- codes("emotion")
parse_answer <- function(content) {
  out <- list(valid = FALSE, problems = NA_character_, relevant = NA, topics = list(character()), proposed_new_topic = NA_character_,
              targets = list(tibble(target = character(), other_name = character(), valence = numeric())),
              emotion = NA_character_, emotion_targets = list(character()), arousal = NA_real_,
              seeks_information = NA, anti_ai_insult = NA)
  x <- tryCatch(fromJSON(content, simplifyVector = FALSE), error = function(e) NULL)
  if (is.null(x) || !is.list(x)) { out$problems <- "not JSON"; return(out) }
  rel <- x$ai_relevant$value
  if (!is.logical(rel) || length(rel) != 1) { out$problems <- "no ai_relevant"; return(out) }
  out$relevant <- rel
  if (!rel) { out$valid <- TRUE; return(out) }
  probs <- character()
  tp <- unique(unlist(x$topics$labels %||% list()))
  tg <- lapply(x$targets %||% list(), function(t) tibble(target = t$target %||% NA_character_,
                                                          other_name = t$other_name %||% NA_character_,
                                                          valence = as.numeric(t$valence %||% NA)))
  tg <- bind_rows(tg); if (!nrow(tg)) tg <- out$targets[[1]]
  et <- unique(vapply(x$emotion$targets %||% list(), function(t) t$target %||% NA_character_, ""))
  em <- x$emotion$label %||% NA_character_
  aro <- as.numeric(x$arousal$value %||% NA)
  if (is.null(x$topics) || is.null(x$emotion) || is.null(x$arousal) || is.null(x$flags)) probs <- c(probs, "missing field")
  if (any(!tp %in% topic_codes)) probs <- c(probs, "unknown topic")
  if (any(!tg$target %in% target_codes)) probs <- c(probs, "unknown target")
  if (!is.na(em) && !em %in% emotion_codes) probs <- c(probs, "unknown emotion")
  if (any(!et %in% tg$target)) probs <- c(probs, "emotion target not among targets")
  if (identical(em, "none") && length(et)) probs <- c(probs, "emotion none with a target")
  if (any(!is.na(tg$valence) & (tg$valence < -1 | tg$valence > 1))) probs <- c(probs, "valence out of range")
  if (!is.na(aro) && (aro < 0 || aro > 100)) probs <- c(probs, "arousal out of range")
  out[c("topics", "proposed_new_topic", "targets", "emotion", "emotion_targets", "arousal", "seeks_information", "anti_ai_insult")] <-
    list(list(tp), x$topics$proposed_new_topic %||% NA_character_, list(tg), em, list(et), aro,
         isTRUE(x$flags$seeks_information), isTRUE(x$flags$anti_ai_insult))
  # Unknown codes or a broken rule make the answer unusable for that field only; JSON that parses with every field
  # present is valid, and its problems are listed
  out$valid <- !"missing field" %in% probs
  out$problems <- if (length(probs)) paste(probs, collapse = "; ") else NA_character_
  out
}

# Each results file is parsed once (responses/<chunk>.rds next to it), not at every check
parse_file <- function(p) {
  rds <- sub("\\.jsonl$", ".rds", p)
  if (file.exists(rds) && file.mtime(rds) >= file.mtime(p)) return(readRDS(rds))
  r <- bc$read_results(m, p)
  r$chunk <- rep(sub("\\.jsonl$", "", basename(p)), nrow(r)); r$file_time <- rep(file.mtime(p), nrow(r))
  r$parsed <- lapply(seq_len(nrow(r)), function(i) if (isTRUE(r$ok[i])) parse_answer(r$content[i]) else
    modifyList(parse_answer("x"), list(problems = paste("failed:", r$error[i]))))
  r$valid <- vapply(r$parsed, function(p) p$valid, TRUE)
  saveRDS(r, rds)
  r
}
collected <- function() {
  f <- list.files(file.path(run_dir, "responses"), "\\.jsonl$", full.names = TRUE)
  if (!length(f)) return(tibble())
  r <- bind_rows(lapply(f, parse_file))
  if (!nrow(r)) return(tibble())
  # A text answered more than once (a retry): the valid answer, else the latest
  r |> arrange(id, desc(valid), desc(file_time)) |> group_by(id) |> slice(1) |> ungroup()
}

write_outputs <- function(r) {
  if (!nrow(r)) return(invisible())
  g <- function(f) lapply(r$parsed, function(p) p[[f]])
  one <- function(f, na) vapply(g(f), function(v) if (is.null(v) || !length(v)) na else v[[1]], na)
  flat <- function(f) vapply(g(f), function(v) paste(unlist(v), collapse = "; "), "")
  cls <- tibble(id = r$id, chunk = r$chunk, ok = r$ok, valid = r$valid, problems = one("problems", NA_character_),
                relevant = one("relevant", NA), topics = flat("topics"), n_topics = lengths(lapply(g("topics"), unlist)),
                proposed_new_topic = one("proposed_new_topic", NA_character_),
                targets = vapply(g("targets"), function(t) paste(t[[1]]$target, collapse = "; "), ""),
                emotion = one("emotion", NA_character_), emotion_targets = flat("emotion_targets"),
                arousal = one("arousal", NA_real_), seeks_information = one("seeks_information", NA),
                anti_ai_insult = one("anti_ai_insult", NA), stop = r$stop, input_tokens = r$input_tokens,
                cached_tokens = r$cached_tokens, output_tokens = r$output_tokens)
  keep <- intersect(c("id", "row", "subreddit", "category", "tier", "group", "kind", "period", "cell", "month", "words"),
                    names(sample))
  cls <- left_join(sample[keep], cls, by = "id")                   # every text of the sample, answered or not
  write_parquet(cls, file.path(run_dir, "classifications.parquet"))
  write_csv(cls, file.path(run_dir, "classifications.csv"), na = "")
  tg <- bind_rows(lapply(seq_len(nrow(r)), function(i) { t <- r$parsed[[i]]$targets[[1]]
    if (is.null(t) || !nrow(t)) NULL else mutate(t, id = r$id[i], .before = 1) }))
  write_csv(if (is.null(tg) || !nrow(tg)) tibble(id = character(), target = character(), other_name = character(),
                                                 valence = numeric()) else tg, file.path(run_dir, "targets.csv"), na = "")
  tp <- tibble(id = rep(r$id, lengths(lapply(g("topics"), unlist))), topic = unlist(lapply(g("topics"), unlist)))
  write_csv(tp, file.path(run_dir, "topics.csv"))
  invisible(cls)
}

# --------------------------------------------------------------------------- 4. --retry-failed

if (flag("retry-failed")) {
  r <- collected()
  done_ids <- if (nrow(r)) r$id[r$valid] else character()
  active <- chunks$id[chunks$chunk %in% vapply(Filter(function(k) k$status %in% c("pending", "submitted"), state$chunks),
                                              function(k) k$chunk, "")]
  todo <- setdiff(sample$id, c(done_ids, active))
  if (!length(todo)) { cat("Nothing to retry: every text has a valid answer or is in a batch still running\n") } else {
    names_ <- vapply(state$chunks, function(k) k$chunk, "")
    round_ <- length(unique(sub("_.*", "", grep("^r[0-9]+_", names_, value = TRUE)))) + 1   # retry round
    new <- tibble(id = todo, chunk = sprintf("r%02d_%03d", round_, ceiling(seq_along(todo) / batch_size)))
    chunks <- bind_rows(chunks, new); write_csv(chunks, chunks_file)
    for (k in unique(new$chunk)) state$chunks[[length(state$chunks) + 1]] <- list(chunk = k, n = sum(new$chunk == k), status = "pending")
    save_state()
    cat(sprintf("%s text(s) without a valid answer go into %d new batch(es)\n", format(length(todo), big.mark = ","),
                length(unique(new$chunk))))
  }
}

# --------------------------------------------------------------------------- 5. submit, check, collect

dry_run <- flag("dry-run"); status_only <- flag("status")
if (dry_run) {
  k1 <- chunks$id[chunks$chunk == state$chunks[[1]]$chunk]
  f <- file.path(run_dir, "dry_run_first_batch.jsonl")
  writeLines(vapply(k1, function(id) bc$line(m, sample[sample$id == id, ][1, ]), ""), f, useBytes = TRUE)
  cat(sprintf("Dry run: the first batch (%d requests, %.1f MB) written to %s. Nothing was sent.\n",
              length(k1), file.size(f) / 1e6, f))
  quit(save = "no")
}
if (!status_only && !flag("yes") && all(chunk_status() == "pending")) {
  cat(sprintf("Send %s texts to %s (about $%.0f)? [y/N] ", format(nrow(sample), big.mark = ","), model_name, est_cost))
  ans <- tolower(trimws(readLines(file("stdin"), n = 1)))
  if (!length(ans) || !ans %in% c("y", "yes")) { cat("Nothing sent.\n"); quit(save = "no") }
}

limit_bytes <- switch(m$provider, openai = 190e6, anthropic = 240e6, gemini = 1.9e9, 1e12)
submit_chunk <- function(i) {
  k <- state$chunks[[i]]$chunk
  ids <- chunks$id[chunks$chunk == k]
  it <- sample[match(ids, sample$id), ]
  f <- file.path(tempdir(), paste0(run_name, "_", k, ".jsonl"))
  writeLines(vapply(seq_len(nrow(it)), function(j) bc$line(m, it[j, ]), ""), f, useBytes = TRUE)
  if (file.size(f) > limit_bytes) stop(sprintf("Batch %s is %.0f MB, over %s's limit: use a smaller --batch-size",
                                               k, file.size(f) / 1e6, m$provider))
  res <- tryCatch(bc$submit(m, f, paste(run_name, k)), error = function(e) e)
  if (m$provider != "mock") unlink(f)
  if (inherits(res, "error")) {
    cat(sprintf("  %s: not accepted yet (%s); tried again at the next check\n", k, conditionMessage(res)))
    set_chunk(i, last_error = conditionMessage(res))
    return(FALSE)
  }
  set_chunk(i, status = "submitted", batch_id = res$batch_id, input_file = res$input_file,
            submitted = format(Sys.time(), "%Y-%m-%dT%H:%M:%S"), last_error = NULL)
  cat(sprintf("  %s: %d texts submitted (%s)\n", k, nrow(it), res$batch_id))
  TRUE
}

check_chunk <- function(i) {
  k <- state$chunks[[i]]
  st <- tryCatch(bc$status(m, k$batch_id), error = function(e) e)
  if (inherits(st, "error")) { cat(sprintf("  %s: status unknown (%s)\n", k$chunk, conditionMessage(st))); return(invisible()) }
  if (st$state == "done") {
    dest <- file.path(run_dir, "responses", paste0(k$chunk, ".jsonl"))
    ok <- tryCatch({ bc$download(m, st, dest, input_file = k$input_file); TRUE }, error = function(e) {
      cat(sprintf("  %s: finished, download failed (%s); tried again at the next check\n", k$chunk, conditionMessage(e))); FALSE })
    if (ok) {
      res <- bc$read_results(m, dest)
      set_chunk(i, status = "collected", collected = format(Sys.time(), "%Y-%m-%dT%H:%M:%S"), results = nrow(res),
                answered = sum(res$ok))
      cat(sprintf("  %s: collected, %d of %d answered\n", k$chunk, sum(res$ok), k$n))
    }
  } else if (st$state %in% c("failed", "expired", "cancelled")) {
    set_chunk(i, status = "failed", message = paste(st$raw, st$message))
    cat(sprintf("  %s: %s %s (its texts can be sent again with --retry-failed)\n", k$chunk, st$state, st$message))
  } else {
    cnt <- st$counts; prog <- if (!is.null(cnt$completed)) sprintf(", %s of %s done", cnt$completed, cnt$total) else
      if (!is.null(cnt$succeeded)) sprintf(", %s done", cnt$succeeded) else ""
    cat(sprintf("  %s: %s%s\n", k$chunk, tolower(st$raw), prog))
  }
}

check_pilot <- function() {
  if (isTRUE(state$pilot_passed)) return(TRUE)
  ip <- which(vapply(state$chunks, function(k) k$chunk, "") == "pilot")
  if (!length(ip) || state$chunks[[ip]]$status != "collected") return(FALSE)
  r <- collected(); r <- r[r$id %in% chunks$id[chunks$chunk == "pilot"], ]
  share <- if (nrow(r)) mean(r$valid) else 0
  probs <- table(unlist(lapply(r$parsed, function(p) p$problems)))
  cat(sprintf("Pilot: %d of %d answers valid (%.0f%%)%s\n", sum(r$valid), state$chunks[[ip]]$n, 100 * share,
              if (length(probs)) paste0("; problems: ", paste(sprintf("%s (%d)", names(probs), probs), collapse = ", ")) else ""))
  if (share < min_valid) {
    bad <- head(r[!r$valid, ], 3)
    cat("Examples:\n"); for (j in seq_len(nrow(bad))) cat(sprintf("  %s: %s | %s\n", bad$id[j], bad$error[j] %||% "",
                                                                   substr(bad$content[j] %||% "", 1, 200)))
    stop(sprintf("Pilot below %.0f%% valid: nothing more sent. Fix the cause, then delete %s to start again.",
                 100 * min_valid, run_dir), call. = FALSE)
  }
  state$pilot_passed <<- TRUE; save_state()
  TRUE
}

repeat {
  cat(format(Sys.time(), "%H:%M"), "checking\n")
  for (i in which(chunk_status() == "submitted")) check_chunk(i)
  pilot_ok <- check_pilot()
  if (!status_only) {
    active <- sum(chunk_status() == "submitted")
    pending <- which(chunk_status() == "pending")
    if (!pilot_ok) pending <- pending[vapply(state$chunks[pending], function(k) k$chunk == "pilot", TRUE)]
    for (i in pending) { if (active >= max_active) break; if (submit_chunk(i)) active <- active + 1 else break }
  }
  r <- collected(); write_outputs(r)
  s <- chunk_status()
  n_valid <- if (nrow(r)) sum(r$valid) else 0
  cat(sprintf("  batches: %d collected, %d running, %d waiting, %d failed | texts with a valid answer: %s of %s\n",
              sum(s == "collected"), sum(s == "submitted"), sum(s == "pending"), sum(s == "failed"),
              format(n_valid, big.mark = ","), format(nrow(sample), big.mark = ",")))
  if (status_only || flag("no-wait") || all(s %in% c("collected", "failed"))) break
  if (!pilot_ok && !any(s == "submitted")) break                     # the pilot could not be submitted
  Sys.sleep(poll_min * 60)
}

# --------------------------------------------------------------------------- 6. summary

r <- collected()
tok <- if (nrow(r)) colSums(r[c("input_tokens", "cached_tokens", "output_tokens")], na.rm = TRUE) else c(0, 0, 0)
cost <- (tok[1] * m$batch_input_per_m + tok[3] * m$batch_output_per_m) / 1e6
s <- chunk_status()
write_json(list(model = model_name, provider = m$provider, api_model = m$api_model, codebook = spec$codebook_file,
                prompt = spec$prompt_file, schema = spec$schema_file, reasoning = reasoning, prompt_version = spec$prompt_version,
                cap = as.integer(cap), seed = seed, texts = nrow(sample), answered = sum(r$ok %||% FALSE),
                valid = sum(r$valid %||% FALSE), relevant = sum(vapply(r$parsed %||% list(), function(p) isTRUE(p$relevant), TRUE)),
                batches = length(s), batches_collected = sum(s == "collected"), batches_failed = sum(s == "failed"),
                input_tokens = tok[[1]], cached_tokens = tok[[2]], output_tokens = tok[[3]],
                cost_at_batch_prices = round(cost, 2), updated = format(Sys.time(), "%Y-%m-%dT%H:%M:%S")),
           file.path(run_dir, "run_info.json"), auto_unbox = TRUE, pretty = TRUE)
if (all(s %in% c("collected", "failed"))) {
  missing <- nrow(sample) - sum(r$valid %||% FALSE)
  cat(sprintf("\nDone: %s of %s texts with a valid answer; cost about $%.2f at batch prices.\n",
              format(sum(r$valid %||% FALSE), big.mark = ","), format(nrow(sample), big.mark = ","), cost))
  if (missing) cat(sprintf("%s text(s) without a valid answer: run again with --retry-failed\n", format(missing, big.mark = ",")))
} else cat("\nNot finished: run the same command again to check, collect and send the rest.\n")
cat("->", file.path(run_dir, "classifications.csv"), "\n")
