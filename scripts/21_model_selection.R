# 21_model_selection.R: which LLM should code the sample? Quality against the hand codes, then cost.
# Provenance: COMM_5500_Project-Analysis scripts/05_model_selection.R (commit cfa247e), brought here on 11 Dec 2026. Unchanged apart from
# paths (one working folder, work_root, in place of source_root), script numbers and file names.
#
# Adapted from the week 15 in-class script (choose a prompt, select data and candidate models, classify each text
# N times per model, compute the quality metric for each run, average the runs within each model, and choose the
# model that meets the quality threshold at the lowest cost). Here the prompt is codebook v1, the data are the
# hand-coded texts (20_hand_sample.R), the output is the structured JSON of config/llm_schema_v1.json, and quality
# is measured on each dimension of the codebook.
#
#   Rscript scripts/21_model_selection.R --sample <hand_sample.csv>      # models code the sample while you hand-code
#   Rscript scripts/21_model_selection.R --coded <hand_coding.xlsx> --score-only   # then score, no new calls
#   Rscript scripts/21_model_selection.R --coded <hand_coding.xlsx> --max-items 5 --iterations 1   # try it first
#   Rscript scripts/21_model_selection.R --coded <hand_coding.xlsx>                               # all models
#   Rscript scripts/21_model_selection.R --coded <file> --only gpt-6-luna claude-haiku-5-5        # some models
#   Rscript scripts/21_model_selection.R --coded <file> --score-only                               # rescore, no calls
#
# Running before the hand coding is done: --sample <hand_sample.csv> (from 20_hand_sample.R, the same rows as the
# coding sheet) sends every text to the models and saves the responses, without scoring and without writing the
# models' answers anywhere you would read them while coding (they stay in the raw .jsonl files: don't open those
# until you have coded, so the hand codes stay blind). Once coded, --coded <file> --score-only scores the saved
# responses; texts already answered are never sent again (responses are kept by text id, model and run).
#
# Options: --coded <xlsx> (the coding sheet from 20_hand_sample.R; scores the rows with ai_relevant filled in) or
#          --sample <csv or xlsx> (texts to send, coded or not), --config <paths.yaml>,
#          --models <csv> (default config/llm_models.csv), --only <models...>, --iterations <N> (default 3),
#          --threshold <score> (default 0.6), --score <metrics, comma-separated> (default
#          topics_micro_f1,targets_micro_f1,emotion_macro_f1), --concurrency <requests at a time> (default 8),
#          --max-items <n> (first n coded texts), --full-n <texts in the full run> (default: the cap-1,000 allocation),
#          --score-only (no API calls: score what is saved), --dry-run (write each model's request, send nothing),
#          --codebook <v1|v2> (default v1: the prompt, schema and codebook of that version), --no-reasoning (the
#          version's prompt and schema without reasoning fields, as the full run 23 uses them), --label <name> (added
#          to the run folder's name). 22_model_selection_round_2.R runs this script with --codebook v2
#
# API keys: docs/API_Keys.txt, one KEY=value line per provider (OPENAI_API_KEY, ANTHROPIC_API_KEY, GEMINI_API_KEY).
# Git ignores it. The first run that calls a model copies docs/API_Keys.example.txt there and stops, so you can fill
# in the placeholders. Keys already set in the environment are used if the file has none. Never printed or saved.
#
# Requests (scripts/llm.R, shared with 23): system message = docs/llm/LLM_Prompt_<codebook>.md; user message = the text as
# JSON ({"subreddit", "kind", "title", "text"}, as the prompt's examples show); structured output =
# config/llm_schema_<codebook>.json (numeric bounds removed for
# the API and checked here instead). OpenAI: chat completions with response_format json_schema. Gemini: its
# OpenAI-compatible endpoint, same request. Anthropic: messages with output_config.format json_schema, the prompt
# cached. reasoning_effort and temperature per model in config/llm_models.csv (blank = the provider's default).
# Every response is saved as it arrives (<outputs_root>/model_selection/raw/<prompt version>/<model>/iter<k>.jsonl), so
# an interrupted run resumes where it stopped, and a changed prompt or schema starts afresh. Responses saved before
# 6 Dec under <work_root>/model_selection/raw/ are copied there on the first run (originals kept).
#
# Quality, per model and run, against the hand codes (texts coded ai_relevant):
#   ai_relevant          accuracy, MCC
#   topics, targets      micro-F1 over labels (and macro-F1 for topics), mean Jaccard; the codes only (other_name
#                        is not scored). On texts the hand coder marked relevant; a model that says "not relevant"
#                        gets no labels there, which counts as misses.
#   emotion              accuracy, macro-F1, Cohen's kappa; emotion targets micro-F1
#   valence, arousal     the model's number in the hand codes' five bands (config/codebook_v1.csv): exact band and
#                        within one band (valence on targets both coded). Valence very negative ... very positive,
#                        arousal very low, low, moderate, high, very high; the pre-6 Dec labels (very low ... very
#                        high, neutral in the middle, on both scales) are still read
#   flags                F1 for seeks_information and anti_ai_insult
#   score                the mean of --score's metrics (default topics, targets and emotion), averaged over runs
# Consistency: share of texts given the same emotion (and the same topics) in every run of a model.
# Cost: tokens used x the model's prices (cached input priced as full input, so an upper bound); the full run is
# projected from the tokens per text at batch prices.
# Choice: the cheapest model whose mean score meets --threshold; the Pareto frontier marks the models no other model
# beats on both score and cost.
#
# Writes <outputs_root>/model_selection/<YYYYMMDD_HHMMSS>/ (outputs/ in the project folder by default; Git ignores it):
#   selection.csv          per model: score (mean, min, max over runs), threshold met, cost per text, projected full
#                          run, Pareto frontier, the choice
#   metrics_by_model.csv   every metric, mean over runs; metrics_by_run.csv: per run; consistency.csv
#   predictions.csv        every parsed response (one row per model, run and text); pareto.png; run_info.json
#   failures.csv           per model and run: hand-coded texts never sent, failed calls and answers that are not valid
#                          JSON, with the commonest error (also printed). Each counts as a miss; a model with no
#                          usable answers gets no cost and is never chosen
#
# Packages: install.packages(c("httr2", "jsonlite", "openxlsx", "dplyr", "readr", "tidyr", "ggplot2", "yaml", "openssl"))

suppressPackageStartupMessages({
  library(httr2); library(jsonlite); library(openxlsx); library(dplyr); library(readr); library(tidyr); library(ggplot2)
})

args <- commandArgs(trailingOnly = TRUE)
opt <- function(name, default = NULL, multi = FALSE) {
  i <- which(args == paste0("--", name))
  if (!length(i)) return(default)
  if (!multi) return(args[i + 1])
  rest <- args[-seq_len(i)]
  stop_at <- which(startsWith(rest, "--"))
  if (length(stop_at)) rest[seq_len(stop_at[1] - 1)] else rest
}
flag <- function(name) paste0("--", name) %in% args
source_helpers <- function() {
  f <- sub("--file=", "", grep("--file=", commandArgs(FALSE), value = TRUE))
  here <- if (length(f)) dirname(f[1]) else if (file.exists("scripts/helpers.R")) "scripts" else "."
  source(file.path(here, "helpers.R")); source(file.path(here, "llm.R"))
}
source_helpers()
repo <- find_repo("21_model_selection.R")
cfg <- yaml::read_yaml(opt("config", file.path(repo, "config", "paths.yaml")))
outputs_root <- if (!is.null(cfg$outputs_root)) cfg$outputs_root else file.path(repo, "outputs")
ms_root <- file.path(outputs_root, "model_selection")          # everything this script writes (Git ignores outputs/)

if (!is.null(opt("coded")) && !is.null(opt("sample"))) stop("Give --coded (scoring) or --sample (before coding), not both")
coded_path <- opt("coded", opt("sample"))
if (is.null(coded_path) || !file.exists(coded_path))
  stop("--coded <hand_coding.xlsx> (coded) or --sample <hand_sample.csv> (not yet coded), from 20_hand_sample.R")
iterations <- as.integer(opt("iterations", "3"))
threshold <- as.numeric(opt("threshold", "0.6"))
score_metrics <- strsplit(opt("score", "topics_micro_f1,targets_micro_f1,emotion_macro_f1"), ",")[[1]]
concurrency <- as.integer(opt("concurrency", "8"))
max_items <- as.integer(opt("max-items", "0"))
score_only <- flag("score-only")
codebook_version <- opt("codebook", "v1")
run_label <- opt("label", NULL)
started <- Sys.time()

# --------------------------------------------------------------------------- the prompt, schema, models, codebook

spec <- load_coding_spec(repo, codebook_version, reasoning = !flag("no-reasoning"))     # scripts/llm.R
prompt_version <- spec$prompt_version

models <- read_csv(opt("models", file.path(repo, "config", "llm_models.csv")), col_types = cols(.default = "c"),
                   na = character()) |>
  filter(tolower(include) == "yes") |>
  mutate(across(c(input_per_m, output_per_m, batch_input_per_m, batch_output_per_m), as.numeric))
only <- opt("only", NULL, multi = TRUE)
if (length(only)) models <- filter(models, model %in% only)
if (!nrow(models)) stop("No models to run (check --only and the include column)")

codebook <- read_csv(file.path(repo, spec$codebook_file), show_col_types = FALSE)
VAL_BANDS <- codebook$code[codebook$field == "valence"]                 # very negative ... very positive
ARO_BANDS <- codebook$code[codebook$field == "arousal"]                 # very low, low, moderate, high, very high
OLD_BANDS <- c(`very low` = 1, low = 2, neutral = 3, high = 4, `very high` = 5)   # both scales' labels before 6 Dec
norm_band <- function(x, bands, what) {      # hand codes in either the current or the pre-6 Dec labels -> current
  x <- tolower(trimws(as.character(x))); i <- match(x, bands)
  old <- is.na(i) & x %in% names(OLD_BANDS); i[old] <- OLD_BANDS[x[old]]
  bad <- unique(x[is.na(i) & !is.na(x) & nzchar(x)])
  if (length(bad)) warning(what, ": label(s) not in the codebook, left out: ", paste(bad, collapse = ", "), call. = FALSE)
  bands[i]
}
val_band <- function(v) as.character(cut(v, c(-Inf, -0.6, -0.2, 0.2, 0.6, Inf), labels = VAL_BANDS, right = FALSE))
aro_band <- function(a) as.character(cut(a, c(-Inf, 20, 40, 60, 80, Inf), labels = ARO_BANDS, right = FALSE))

full_n <- as.numeric(opt("full-n", sum(read_csv(file.path(repo, "config", "allocation_full_run_20261206.csv"), show_col_types = FALSE)$n_cap1000)))

# --------------------------------------------------------------------------- the hand codes (gold)

all_rows <- if (grepl("\\.csv$", coded_path, ignore.case = TRUE)) {
  as.data.frame(read_csv(coded_path, col_types = cols(.default = "c"), na = c("", "NA")))
} else read.xlsx(coded_path, sheet = "coding", na.strings = c("", "NA"))
all_rows[] <- lapply(all_rows, function(x) if (is.character(x)) trimws(x) else x)
if (max_items > 0) all_rows <- head(all_rows, max_items)
tf <- function(x) ifelse(is.na(x), NA, tolower(as.character(x)) %in% c("true", "1", "yes"))
sheet <- all_rows[!is.na(all_rows$ai_relevant), ]              # the hand-coded rows (none yet: models code, no scoring)
if (!nrow(sheet) && score_only) stop("No coded rows in ", coded_path, " (ai_relevant is blank everywhere): nothing to score")
codes_of <- function(df, cols) lapply(seq_len(nrow(df)), function(i) {
  v <- unlist(df[i, intersect(cols, names(df))], use.names = FALSE); unique(v[!is.na(v) & nzchar(v)])
})
gold <- tibble(
  id = sheet$id, relevant = tf(sheet$ai_relevant),
  topics = codes_of(sheet, paste0("topic_", 1:3)),
  targets = codes_of(sheet, paste0("target_", 1:3)),
  valence = lapply(seq_len(nrow(sheet)), function(i) {
    t <- unlist(sheet[i, paste0("target_", 1:3)]); v <- unlist(sheet[i, paste0("valence_", 1:3)])
    ok <- !is.na(t) & !is.na(v); setNames(norm_band(v[ok], VAL_BANDS, "valence"), t[ok])
  }),
  emotion = sheet$emotion, emotion_targets = codes_of(sheet, paste0("emotion_target_", 1:2)),
  arousal = norm_band(sheet$arousal, ARO_BANDS, "arousal"), seeks_information = tf(sheet$seeks_information), anti_ai_insult = tf(sheet$anti_ai_insult))
items <- tibble(id = all_rows$id, subreddit = all_rows$subreddit, kind = all_rows$kind, title = all_rows$title,
                text = all_rows$text)                            # every text in the file is sent, coded or not
cat(sprintf("%d texts (%d hand-coded, %d about AI); %d models x %d runs; codebook %s%s; prompt version %s\n", nrow(items),
            nrow(gold), sum(gold$relevant), nrow(models), iterations, codebook_version,
            if (spec$reasoning) "" else " without reasoning", prompt_version))
# Hand codes that are not codes of this codebook (e.g. a v1 code left in a v2 workbook) can never be matched
known <- codebook$code[codebook$field %in% c("topic", "target", "emotion")]
used <- c(unlist(gold$topics), unlist(gold$targets), unlist(gold$emotion_targets), gold$emotion)
unknown <- sort(table(used[!is.na(used) & !used %in% known]), decreasing = TRUE)
if (length(unknown)) cat(sprintf("Note: hand codes not in %s (no model can match them): %s\n", spec$codebook_file,
                                 paste(sprintf("%s (%d)", names(unknown), unknown), collapse = ", ")))

# --------------------------------------------------------------------------- requests

client <- make_llm_client(repo, spec)                           # scripts/llm.R: the same calls as 23's full run
build_body <- client$build_body; build_request <- client$build_request; read_response <- client$read_response

raw_dir <- file.path(ms_root, "raw", prompt_version)
# Until 6 Dec responses were saved under <work_root>/model_selection/raw/: copy any missing here (originals kept), so
# texts already answered are not sent again
old_raw <- if (!is.null(cfg$work_root)) file.path(cfg$work_root, "model_selection", "raw", prompt_version) else ""
if (nzchar(old_raw) && dir.exists(old_raw)) {
  old_files <- list.files(old_raw, "\\.jsonl$", recursive = TRUE)
  new_files <- old_files[!file.exists(file.path(raw_dir, old_files))]
  for (f in new_files) {
    dir.create(dirname(file.path(raw_dir, f)), recursive = TRUE, showWarnings = FALSE)
    file.copy(file.path(old_raw, f), file.path(raw_dir, f))
  }
  if (length(new_files)) cat(sprintf("Copied %d saved response file(s) from %s to %s (originals kept)\n",
                                     length(new_files), old_raw, raw_dir))
}
raw_file <- function(model, k) file.path(raw_dir, gsub("[^A-Za-z0-9._-]", "_", model), sprintf("iter%d.jsonl", k))
read_raw <- function(f) {
  if (!file.exists(f)) return(list())
  lapply(readLines(f, warn = FALSE, encoding = "UTF-8"), fromJSON, simplifyVector = FALSE)
}

# The mock provider (tests only): answers from the hand codes, right with probability q (api_model "mock-<q>")
mock_response <- function(m, it, k) {
  if (m$api_model == "mock-fail") return(list(ok = FALSE, status = 404, error = "mock: the model does not exist"))
  q <- as.numeric(sub("^mock-", "", m$api_model)); g <- gold[gold$id == it$id, ]
  if (!nrow(g)) g <- tibble(relevant = TRUE, topics = list("ai_art"), targets = list("ai_technology"),
                            valence = list(c(ai_technology = "negative")), emotion = "anger",
                            emotion_targets = list("ai_technology"), arousal = "high",
                            seeks_information = FALSE, anti_ai_insult = FALSE)      # no hand codes yet
  set.seed(sum(utf8ToInt(paste(m$model, it$id, k))))
  pick <- function(right, wrong) if (runif(1) < q) right else wrong
  tg <- if (length(g$targets[[1]])) g$targets[[1]] else character()
  vb <- g$valence[[1]]
  mid <- setNames(c(-0.8, -0.4, 0, 0.4, 0.8), VAL_BANDS)
  ab <- setNames(c(10, 30, 50, 70, 90), ARO_BANDS)
  out <- list(
    ai_relevant = list(reasoning = "mock", value = pick(g$relevant, !g$relevant)),
    topics = list(reasoning = "mock", labels = as.list(pick(g$topics[[1]], "education")), proposed_new_topic = NULL),
    targets = lapply(tg, function(t) list(target = t, other_name = NULL, reasoning = "mock",
                                          valence = pick(unname(mid[vb[t]] %||% 0), 0.9))),
    emotion = list(reasoning = "mock", label = pick(g$emotion, "amusement"),
                   targets = lapply(intersect(g$emotion_targets[[1]], tg), function(t) list(target = t, other_name = NULL))),
    arousal = list(reasoning = "mock", value = pick(unname(ab[g$arousal] %||% 50), 95)),
    flags = list(seeks_information = isTRUE(g$seeks_information), anti_ai_insult = isTRUE(g$anti_ai_insult)))
  list(ok = TRUE, status = 200, content = as.character(toJSON(out, auto_unbox = TRUE, null = "null")), stop = "stop",
       input_tokens = 6000, cached_tokens = 0, output_tokens = 400, reasoning_tokens = NA)
}
`%||%` <- function(a, b) if (is.null(a) || length(a) == 0 || all(is.na(a))) b else a

run_model <- function(m, k) {
  f <- raw_file(m$model, k)
  done <- read_raw(f)
  ok_ids <- vapply(Filter(function(r) isTRUE(r$ok), done), function(r) r$id, "")
  todo <- items[!items$id %in% ok_ids, ]
  if (!nrow(todo) || score_only) return(invisible())
  dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)
  cat(sprintf("  %s, run %d: %d texts\n", m$model, k, nrow(todo)))
  save <- function(it, r) {
    r$id <- it$id; r$model <- m$model; r$iteration <- k; r$time <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S")
    cat(as.character(toJSON(r, auto_unbox = TRUE, null = "null")), "\n", file = f, append = TRUE, sep = "")
  }
  if (m$provider == "mock") {
    for (i in seq_len(nrow(todo))) save(todo[i, ], mock_response(m, todo[i, ], k))
    return(invisible())
  }
  for (start in seq(1, nrow(todo), by = 50)) {                   # in blocks, so progress is saved as it goes
    blk <- todo[start:min(start + 49, nrow(todo)), ]
    reqs <- lapply(seq_len(nrow(blk)), function(i) build_request(m, blk[i, ]))
    resps <- req_perform_parallel(reqs, on_error = "continue", progress = FALSE, max_active = concurrency)
    for (i in seq_len(nrow(blk))) save(blk[i, ], read_response(m, resps[[i]]))
  }
}

if (flag("dry-run")) {                       # the request each model would get for the first text, without the key
  d <- file.path(ms_root, "dry_run")
  dir.create(d, recursive = TRUE, showWarnings = FALSE)
  for (j in seq_len(nrow(models))) {
    if (models$provider[j] == "mock") next
    b <- build_body(models[j, ], items[1, ])
    writeLines(c(b$url, as.character(toJSON(b$body, auto_unbox = TRUE, null = "null", json_verbatim = TRUE, pretty = TRUE))),
               file.path(d, paste0(gsub("[^A-Za-z0-9._-]", "_", models$model[j]), ".json")), useBytes = TRUE)
  }
  cat("Requests written to", d, "(first line: the URL; no keys). Nothing was sent.\n")
  quit(save = "no")
}

if (!score_only) {
  cat("Calling the models (responses saved as they arrive; rerun to resume)\n")
  for (j in seq_len(nrow(models))) for (k in seq_len(iterations)) run_model(models[j, ], k)
}
if (!nrow(gold)) {
  cat(sprintf("\nNo hand codes yet: the models' responses are saved in %s (don't open them until you have coded).\n", raw_dir),
      "Once coded, score them without new calls:\n",
      sprintf("  Rscript scripts/21_model_selection.R --coded <your coded hand_coding.xlsx> --score-only --iterations %d\n", iterations),
      sep = "")
  quit(save = "no")
}

# --------------------------------------------------------------------------- parse

parse_one <- function(r) {
  base <- list(id = r$id, model = r$model, iteration = r$iteration, ok = isTRUE(r$ok), error = r$error %||% NA_character_,
               input_tokens = r$input_tokens %||% NA, output_tokens = r$output_tokens %||% NA,
               reasoning_tokens = r$reasoning_tokens %||% NA, valid = FALSE, problems = NA_character_)
  if (!isTRUE(r$ok)) return(base)
  x <- tryCatch(fromJSON(r$content, simplifyVector = FALSE), error = function(e) NULL)
  if (is.null(x)) { base$problems <- paste("not JSON; stop:", r$stop %||% "?"); return(base) }
  tg <- vapply(x$targets %||% list(), function(t) t$target %||% NA_character_, "")
  vl <- vapply(x$targets %||% list(), function(t) as.numeric(t$valence %||% NA), 0)
  et <- vapply(x$emotion$targets %||% list(), function(t) t$target %||% NA_character_, "")
  aro <- as.numeric(x$arousal$value %||% NA)
  probs <- c(if (any(!et %in% tg)) "emotion target not among targets",
             if (identical(x$emotion$label, "none") && length(et)) "emotion none with a target",
             if (any(!is.na(vl) & (vl < -1 | vl > 1))) "valence out of range",
             if (!is.na(aro) && (aro < 0 || aro > 100)) "arousal out of range")
  modifyList(base, list(
    valid = TRUE, problems = if (length(probs)) paste(probs, collapse = "; ") else NA_character_,
    relevant = isTRUE(x$ai_relevant$value),
    topics = list(unique(unlist(x$topics$labels %||% list()))), proposed_new_topic = x$topics$proposed_new_topic %||% NA_character_,
    targets = list(unique(tg[!is.na(tg)])), valence = list(setNames(val_band(vl), tg)),
    emotion = x$emotion$label %||% NA_character_, emotion_targets = list(unique(et[!is.na(et)])),
    arousal = aro_band(aro), arousal_value = aro, valence_values = paste(sprintf("%s=%s", tg, vl), collapse = "; "),
    seeks_information = isTRUE(x$flags$seeks_information), anti_ai_insult = isTRUE(x$flags$anti_ai_insult)))
}
recs <- unlist(lapply(seq_len(nrow(models)), function(j) unlist(lapply(seq_len(iterations), function(k)
  read_raw(raw_file(models$model[j], k))), recursive = FALSE)), recursive = FALSE)
recs <- Filter(function(r) r$id %in% gold$id, recs)
if (!length(recs)) stop("No saved responses for these models and this prompt version (", prompt_version, ")")
pred <- bind_rows(lapply(recs, function(r) { p <- parse_one(r); as_tibble(lapply(p, function(v) if (is.list(v)) v else v)) }))
pred <- pred |> group_by(model, iteration, id) |> slice_tail(n = 1) |> ungroup()   # the latest answer per text

# Per model and run: hand-coded texts never sent (no saved response, e.g. coded on another sample), failed calls
# (saved, retried on the next run without --score-only) and answers that are not valid JSON
failures <- tidyr::expand_grid(model = models$model, iteration = seq_len(iterations)) |>
  left_join(pred |> group_by(model, iteration) |>
              summarise(answered_or_tried = n_distinct(id), failed_calls = sum(!ok), not_valid_json = sum(ok & !valid),
                        top_error = { e <- c(error[!ok], problems[ok & !valid]); e <- e[!is.na(e)]
                                      if (length(e)) names(sort(table(substr(e, 1, 160)), decreasing = TRUE))[1] else NA_character_ },
                        .groups = "drop"), by = c("model", "iteration")) |>
  mutate(across(c(answered_or_tried, failed_calls, not_valid_json), ~ coalesce(.x, 0L)),
         not_sent = nrow(gold) - answered_or_tried) |>
  select(model, iteration, not_sent, failed_calls, not_valid_json, top_error) |>
  filter(not_sent + failed_calls + not_valid_json > 0)
if (nrow(failures)) {
  cat("\nHand-coded texts without a usable answer (each counts as a miss). Run again without --score-only to send the",
      "texts not yet sent and retry the failed calls:\n")
  print(as.data.frame(failures), row.names = FALSE, right = FALSE)
}

# --------------------------------------------------------------------------- metrics

set_f1 <- function(g, p) {                                         # micro-F1 over label sets
  if (!length(g)) return(NA_real_)                                 # nothing to compare (e.g. every answer failed)
  tp <- sum(mapply(function(a, b) length(intersect(a, b)), g, p)); fp <- sum(lengths(p)) - tp; fn <- sum(lengths(g)) - tp
  if (tp + fp + fn == 0) return(NA_real_); 2 * tp / (2 * tp + fp + fn)
}
macro_f1_sets <- function(g, p) {
  labs <- unique(c(unlist(g), unlist(p)))
  if (!length(labs)) return(NA_real_)
  mean(vapply(labs, function(l) set_f1(lapply(g, function(x) intersect(x, l)), lapply(p, function(x) intersect(x, l))), 0))
}
jaccard <- function(g, p) mean(mapply(function(a, b) if (!length(union(a, b))) 1 else length(intersect(a, b)) / length(union(a, b)), g, p))
kappa <- function(a, b) {
  ok <- !is.na(a) & !is.na(b); a <- a[ok]; b <- b[ok]; if (!length(a)) return(NA_real_)
  labs <- union(a, b); po <- mean(a == b)
  pe <- sum(vapply(labs, function(l) mean(a == l) * mean(b == l), 0)); if (pe == 1) return(NA_real_); (po - pe) / (1 - pe)
}
mcc <- function(a, b) {
  ok <- !is.na(a) & !is.na(b); a <- a[ok]; b <- b[ok]
  tp <- sum(a & b); tn <- sum(!a & !b); fp <- sum(!a & b); fn <- sum(a & !b)
  d <- sqrt(as.numeric(tp + fp) * (tp + fn) * (tn + fp) * (tn + fn)); if (d == 0) NA_real_ else (tp * tn - fp * fn) / d
}
bin_f1 <- function(a, b) { ok <- !is.na(a) & !is.na(b); set_f1(lapply(a[ok], function(x) if (x) "y" else character()),
                                                                lapply(b[ok], function(x) if (x) "y" else character())) }
band_agree <- function(g, p, bands, within = 0) {
  ok <- !is.na(g) & !is.na(p); if (!any(ok)) return(NA_real_)
  mean(abs(match(g[ok], bands) - match(p[ok], bands)) <= within)
}

score_run <- function(d) {
  d <- left_join(gold, d, by = "id", suffix = c("", "_m"))
  answered <- d$valid %in% TRUE
  ans_vec <- answered; n_answered <- sum(answered)                 # tibble() below makes 'answered' the count
  rel <- d$relevant                                               # texts the hand coder marked about AI
  none <- function(v) ifelse(answered & d$relevant_m %in% TRUE, v, list(character()))   # no answer or "not AI": no labels
  tp <- none(d$topics_m); tg <- none(d$targets_m); et <- none(d$emotion_targets_m)
  em <- ifelse(answered & d$relevant_m %in% TRUE, d$emotion_m, NA)
  vpairs <- do.call(rbind, lapply(which(rel & answered), function(i) {
    g <- d$valence[[i]]; p <- d$valence_m[[i]]; t <- intersect(names(g), names(p))
    if (length(t)) data.frame(g = unname(g[t]), p = unname(p[t])) else NULL
  }))
  tibble(
    texts = nrow(d), answered = n_answered, invalid_or_failed = nrow(d) - n_answered, rule_problems = sum(!is.na(d$problems)),
    relevant_accuracy = mean(d$relevant == d$relevant_m, na.rm = TRUE), relevant_mcc = mcc(d$relevant, d$relevant_m),
    topics_micro_f1 = set_f1(d$topics[rel], tp[rel]), topics_macro_f1 = macro_f1_sets(d$topics[rel], tp[rel]),
    topics_jaccard = jaccard(d$topics[rel], tp[rel]),
    proposed_new_topics = sum(!is.na(d$proposed_new_topic) & ans_vec),
    targets_micro_f1 = set_f1(d$targets[rel], tg[rel]), targets_jaccard = jaccard(d$targets[rel], tg[rel]),
    emotion_accuracy = mean(d$emotion[rel] == em[rel], na.rm = TRUE),
    emotion_macro_f1 = macro_f1_sets(lapply(d$emotion[rel], function(x) if (is.na(x)) character() else x),
                                     lapply(em[rel], function(x) if (is.na(x)) character() else x)),
    emotion_kappa = kappa(d$emotion[rel], em[rel]),
    emotion_targets_micro_f1 = set_f1(d$emotion_targets[rel], et[rel]),
    valence_pairs = if (is.null(vpairs)) 0L else nrow(vpairs),
    valence_band_exact = if (is.null(vpairs)) NA_real_ else band_agree(vpairs$g, vpairs$p, VAL_BANDS),
    valence_band_within_one = if (is.null(vpairs)) NA_real_ else band_agree(vpairs$g, vpairs$p, VAL_BANDS, 1),
    arousal_band_exact = band_agree(d$arousal[rel], d$arousal_m[rel], ARO_BANDS),
    arousal_band_within_one = band_agree(d$arousal[rel], d$arousal_m[rel], ARO_BANDS, 1),
    seeks_information_f1 = bin_f1(d$seeks_information[rel], d$seeks_information_m[rel]),
    anti_ai_insult_f1 = bin_f1(d$anti_ai_insult[rel], d$anti_ai_insult_m[rel]),
    input_tokens = sum(d$input_tokens, na.rm = TRUE), output_tokens = sum(d$output_tokens, na.rm = TRUE),
    reasoning_tokens = sum(d$reasoning_tokens, na.rm = TRUE))
}
names(pred)[names(pred) %in% c("relevant", "topics", "targets", "valence", "emotion", "emotion_targets", "arousal",
                               "seeks_information", "anti_ai_insult")] <-
  paste0(names(pred)[names(pred) %in% c("relevant", "topics", "targets", "valence", "emotion", "emotion_targets", "arousal",
                                        "seeks_information", "anti_ai_insult")], "_m")
by_run <- pred |> group_by(model, iteration) |> group_modify(~ score_run(.x)) |> ungroup()
missing <- setdiff(score_metrics, names(by_run))
if (length(missing)) stop("Unknown --score metric(s): ", paste(missing, collapse = ", "))
by_run$score <- rowMeans(by_run[score_metrics], na.rm = TRUE)
by_run <- mutate(by_run, across(where(is.double), ~ ifelse(is.nan(.x), NA_real_, .x)))   # no answers: NA, not NaN
by_run <- left_join(by_run, models |> select(model, input_per_m, output_per_m, batch_input_per_m, batch_output_per_m), by = "model") |>
  mutate(cost = (input_tokens * input_per_m + output_tokens * output_per_m) / 1e6,
         cost_per_text = if_else(answered > 0, cost / answered, NA_real_),
         projected_full_run_batch = if_else(answered > 0, full_n * ((input_tokens / answered) * batch_input_per_m +
                                                (output_tokens / answered) * batch_output_per_m) / 1e6, NA_real_))

by_model <- by_run |> group_by(model) |>
  summarise(runs = n(), score_min = suppressWarnings(min(score, na.rm = TRUE)), score_max = suppressWarnings(max(score, na.rm = TRUE)),
            across(c(score, where(is.numeric) & !any_of(c("iteration", "runs", "score_min", "score_max"))), ~ mean(.x, na.rm = TRUE)),
            .groups = "drop") |>
  mutate(across(where(is.double), ~ ifelse(is.nan(.x) | is.infinite(.x), NA_real_, .x)))
consistency <- pred |> filter(valid) |> group_by(model, id) |>
  summarise(runs = n(), same_emotion = n_distinct(emotion_m) == 1,
            same_topics = n_distinct(vapply(topics_m, function(x) paste(sort(x), collapse = "|"), "")) == 1, .groups = "drop") |>
  filter(runs > 1) |> group_by(model) |>
  summarise(texts = n(), same_emotion_every_run = mean(same_emotion), same_topics_every_run = mean(same_topics), .groups = "drop")

# Choice: cheapest model meeting the threshold; Pareto frontier = no other model both scores higher and costs less
sel <- by_model |>
  transmute(model, score, score_min, score_max, meets_threshold = !is.na(score) & score >= threshold, cost_per_text,
            projected_full_run_batch, invalid_or_failed, rule_problems) |>
  arrange(projected_full_run_batch)
sel$pareto_frontier <- vapply(seq_len(nrow(sel)), function(i) {   # models with no usable answers are left off
  if (is.na(sel$score[i]) || is.na(sel$projected_full_run_batch[i])) return(FALSE)
  o <- sel[-i, ][!is.na(sel$score[-i]) & !is.na(sel$projected_full_run_batch[-i]), ]
  !any(o$score > sel$score[i] & o$projected_full_run_batch <= sel$projected_full_run_batch[i]) &
    !any(o$score >= sel$score[i] & o$projected_full_run_batch < sel$projected_full_run_batch[i])
}, TRUE)
chosen <- sel$model[sel$meets_threshold][1]
sel$chosen <- sel$model %in% chosen
sel <- left_join(sel, consistency |> select(model, same_emotion_every_run, same_topics_every_run), by = "model")

# --------------------------------------------------------------------------- write

run_dir <- file.path(ms_root, paste0(format(started, "%Y%m%d_%H%M%S"), if (!is.null(run_label)) paste0("_", run_label)))
dir.create(run_dir, recursive = TRUE)
flat <- function(v) vapply(v, function(x) paste(x, collapse = "; "), "")
write_csv(pred |> mutate(across(c(topics_m, targets_m, emotion_targets_m), flat),
                         valence_m = vapply(valence_m, function(x) paste(names(x), x, sep = "=", collapse = "; "), "")),
          file.path(run_dir, "predictions.csv"))
write_csv(by_run, file.path(run_dir, "metrics_by_run.csv"))
write_csv(by_model, file.path(run_dir, "metrics_by_model.csv"))
write_csv(consistency, file.path(run_dir, "consistency.csv"))
write_csv(sel, file.path(run_dir, "selection.csv"))
write_csv(failures, file.path(run_dir, "failures.csv"))

p <- ggplot(filter(sel, !is.na(score), !is.na(projected_full_run_batch)), aes(projected_full_run_batch, score)) +
  geom_hline(yintercept = threshold, linetype = "dashed", colour = "grey50") +
  geom_errorbar(aes(ymin = score_min, ymax = score_max), width = 0, colour = "grey60") +
  geom_point(aes(colour = pareto_frontier, shape = chosen), size = 3) +
  geom_text(aes(label = model), hjust = -0.12, size = 3) +
  scale_x_log10(labels = scales::label_dollar()) +
  scale_colour_manual(values = c(`TRUE` = "#1F4E79", `FALSE` = "grey60"), labels = c(`TRUE` = "on the frontier", `FALSE` = "dominated")) +
  scale_shape_manual(values = c(`TRUE` = 17, `FALSE` = 16), labels = c(`TRUE` = "chosen", `FALSE` = "")) +
  labs(x = sprintf("Projected cost of the full run (%s texts, batch prices, log scale)", format(full_n, big.mark = ",")),
       y = "Score (mean over runs; bars: min-max)", colour = NULL, shape = NULL,
       title = "Model selection: quality against the hand codes, and cost",
       subtitle = sprintf("Score: mean of %s. Dashed: threshold %.2f.", paste(score_metrics, collapse = ", "), threshold)) +
  theme_minimal(base_size = 11) + theme(legend.position = "bottom")
ggsave(file.path(run_dir, "pareto.png"), p, width = 9, height = 6, dpi = 150)

write_json(list(run = basename(run_dir), started = format(started, "%Y-%m-%dT%H:%M:%S"),
                finished = format(Sys.time(), "%Y-%m-%dT%H:%M:%S"), command = c("21_model_selection.R", args),
                coded_file = coded_path, texts = nrow(gold), texts_about_ai = sum(gold$relevant), iterations = iterations,
                models = models$model, codebook = spec$codebook_file, prompt = spec$prompt_file, schema = spec$schema_file,
                reasoning = spec$reasoning,
                prompt_version = prompt_version, score = score_metrics, threshold = threshold, full_n = full_n,
                chosen = chosen %||% NA), file.path(run_dir, "run_info.json"), auto_unbox = TRUE, pretty = TRUE)

print(as.data.frame(sel |> transmute(model, score = round(score, 3), meets = meets_threshold, failed = invalid_or_failed,
                                     per_text = round(cost_per_text, 5), full_run = round(projected_full_run_batch),
                                     frontier = pareto_frontier, chosen)), row.names = FALSE)
cat(if (length(chosen) && !is.na(chosen)) sprintf("\nChosen: %s (cheapest with score >= %.2f)\n", chosen, threshold)
    else sprintf("\nNo model reaches %.2f: see selection.csv and metrics_by_model.csv\n", threshold))
cat("->", run_dir, "\n")
