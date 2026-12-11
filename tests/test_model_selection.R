# Tests for scripts/21_model_selection.R with mock models (no API keys, no network).
#   Rscript tests/test_model_selection.R        from the repo folder (set SELECT_TEST_DIR to keep the outputs)
# Mock models answer from the hand codes, right with probability q (api_model "mock-<q>"). Checks: the requests
# each provider would get (--dry-run), parsing and every metric, scores ordered by q, the cheapest model above the
# threshold chosen, the Pareto frontier, resuming without new calls, and --score-only.

suppressPackageStartupMessages({ library(readr); library(dplyr); library(jsonlite); library(openxlsx) })
# Windows: temporary paths with forward slashes (they are written into YAML, where a backslash starts an escape),
# every argument to Rscript quoted (the repo path has spaces and commas), and no `env` (system2 sets it only on Unix)
tempdir <- function(...) chartr("\\", "/", base::tempdir(...))
system2 <- function(command, args = character(), ..., env = character())
  base::system2(command, shQuote(args), ..., env = if (.Platform$OS.type == "windows") character() else env)
repo <- normalizePath(if (file.exists("scripts/21_model_selection.R")) "." else "..")
fails <- 0
check <- function(label, ok) { cat(if (isTRUE(ok)) "ok  " else "FAIL", label, "\n"); if (!isTRUE(ok)) fails <<- fails + 1 }

tmp <- Sys.getenv("SELECT_TEST_DIR", file.path(tempdir(), "select_test"))
unlink(tmp, recursive = TRUE); dir.create(tmp, recursive = TRUE)
cb <- read_csv(file.path(repo, "config", "codebook_v1.csv"), show_col_types = FALSE)
codes <- function(f) cb$code[cb$field == f]
set.seed(9)
n <- 40
tg1 <- sample(codes("target"), n, TRUE)
coding <- data.frame(
  row = 1:n, id = sprintf("t1_x%02d", 1:n), subreddit = sample(c("antiai", "jobs", "Ohio"), n, TRUE), category = "x",
  kind = sample(c("post", "comment"), n, TRUE), period = "2025", title = NA, text = paste("AI text number", 1:n),
  ai_relevant = c(rep("true", n - 4), rep("false", 4)),
  topic_1 = sample(codes("topic"), n, TRUE), topic_2 = ifelse(runif(n) < 0.3, sample(codes("topic"), n, TRUE), NA),
  topic_3 = NA, proposed_new_topic = NA, target_1 = tg1, valence_1 = sample(codes("valence"), n, TRUE),
  target_2 = NA, valence_2 = NA, target_3 = NA, valence_3 = NA, other_name = NA,
  emotion = sample(codes("emotion"), n, TRUE), emotion_target_1 = tg1, emotion_target_2 = NA,
  arousal = sample(codes("arousal"), n, TRUE), seeks_information = sample(c("true", "false"), n, TRUE),
  anti_ai_insult = "false", reasoning = NA)
coding$title[coding$kind == "post"] <- "A title"
coding[coding$ai_relevant == "false", c("topic_1", "topic_2", "target_1", "valence_1", "emotion", "emotion_target_1", "arousal")] <- NA
coding$emotion_target_1[coding$emotion %in% "none"] <- NA
coded <- file.path(tmp, "hand_coding_coded.xlsx")
write.xlsx(list(coding = coding), coded)

models <- tibble::tribble(
  ~model,        ~provider,   ~api_model,         ~input_per_m, ~output_per_m, ~batch_input_per_m, ~batch_output_per_m,
  "mock-best",   "mock",      "mock-0.95",        2,            10,            1,                  5,
  "mock-good",   "mock",      "mock-0.7",         0.2,          1,             0.1,                0.5,
  "mock-poor",   "mock",      "mock-0.2",         0.1,          0.5,           0.05,               0.25,
  "openai-x",    "openai",    "gpt-6-luna",       0.1,          0.5,           0.05,               0.25,
  "anthropic-x", "anthropic", "claude-haiku-5-5", 0.1,          0.5,           0.05,               0.25,
  "gemini-x",    "gemini",    "gemini-2.5-flash-lite", 0.1,     0.4,           0.05,               0.2) |>
  mutate(reasoning_effort = c("", "", "", "minimal", "", ""), temperature = "", max_tokens = "4000", include = "yes", notes = "")
write_csv(models, file.path(tmp, "models.csv"))
write_csv(bind_rows(models, mutate(models[1, ], model = "mock-new", api_model = "mock-0.7")), file.path(tmp, "models2.csv"))
cfg <- file.path(tmp, "paths.yaml")
writeLines(c(sprintf('work_root: "%s"', file.path(tmp, "work")), sprintf('outputs_root: "%s"', file.path(tmp, "outputs"))), cfg)
run <- function(...) {
  out <- system2(file.path(R.home("bin"), "Rscript"), c(file.path(repo, "scripts", "21_model_selection.R"), "--config", cfg,
                 "--coded", coded, "--models", file.path(tmp, "models.csv"), ...), stdout = TRUE, stderr = TRUE, env = "LC_ALL=C.UTF-8")
  if (!is.null(attr(out, "status"))) { cat(out, sep = "\n"); stop("21_model_selection.R failed") }
  out
}

# 1. The requests (dry run): no keys needed, nothing sent
run("--dry-run")
dr <- file.path(tmp, "outputs", "model_selection", "dry_run")
body <- function(m) fromJSON(paste(readLines(file.path(dr, paste0(m, ".json")))[-1], collapse = "\n"), simplifyVector = FALSE)
url <- function(m) readLines(file.path(dr, paste0(m, ".json")))[1]
o <- body("openai-x"); a <- body("anthropic-x"); g <- body("gemini-x")
check("OpenAI: chat completions, json_schema strict, the codebook schema, reasoning_effort",
      url("openai-x") == "https://api.openai.com/v1/chat/completions" && o$response_format$type == "json_schema" &&
        isTRUE(o$response_format$json_schema$strict) && length(o$response_format$json_schema$schema$properties$topics$anyOf[[1]]$properties$labels$items$enum) == 26 &&
        o$reasoning_effort == "minimal")
check("OpenAI: system = the prompt, user = the text as JSON",
      grepl("^You are coding Reddit posts", o$messages[[1]]$content) && fromJSON(o$messages[[2]]$content)$text == "AI text number 1")
check("numeric bounds removed from the API schema (checked in R instead)", !grepl("minimum|maximum", toJSON(o$response_format)))
check("Anthropic: output_config.format json_schema, prompt cached",
      url("anthropic-x") == "https://api.anthropic.com/v1/messages" && a$output_config$format$type == "json_schema" &&
        a$system[[1]]$cache_control$type == "ephemeral" && !is.null(a$output_config$format$schema$properties$emotion))
check("Gemini: OpenAI-compatible endpoint, same request", grepl("generativelanguage.googleapis.com/v1beta/openai/chat/completions", url("gemini-x")) &&
        g$response_format$type == "json_schema")
check("no API key written anywhere", !any(grepl("Bearer|x-api-key|sk-", unlist(lapply(list.files(dr, full.names = TRUE), readLines)))))

# 2. A run with the mock models
out <- run("--only", "mock-best", "mock-good", "mock-poor", "--iterations", "2")
latest <- function() tail(sort(grep("/[0-9]{8}_[0-9]{6}(_[A-Za-z0-9_]+)?$", list.dirs(file.path(tmp, "outputs", "model_selection"), recursive = FALSE), value = TRUE)), 1)
d <- latest()
sel <- read_csv(file.path(d, "selection.csv"), show_col_types = FALSE)
bym <- read_csv(file.path(d, "metrics_by_model.csv"), show_col_types = FALSE)
pred <- read_csv(file.path(d, "predictions.csv"), show_col_types = FALSE)
sc <- setNames(sel$score, sel$model)
check("every text answered, 3 models x 2 runs x 40 texts", nrow(pred) == 240 && all(pred$valid))
check("scores follow the mocks' accuracy (0.95 > 0.7 > 0.2)", sc[["mock-best"]] > sc[["mock-good"]] && sc[["mock-good"]] > sc[["mock-poor"]])
check("a perfect answer key scores near 1 (mock-best)", sc[["mock-best"]] > 0.85)
check("chosen: the cheapest model above 0.6 (mock-good, not the dearer mock-best)",
      identical(sel$model[sel$chosen], "mock-good") && sel$meets_threshold[sel$model == "mock-best"])
check("Pareto frontier: mock-good and mock-best on it, mock-poor on it only if cheapest",
      all(sel$pareto_frontier[sel$model %in% c("mock-good", "mock-best")]))
check("costs: 6,000 + 400 tokens per text at each model's prices",
      isTRUE(all.equal(sel$cost_per_text[sel$model == "mock-good"], (6000 * 0.2 + 400 * 1) / 1e6)))
check("full run projected at batch prices for the cap-1,000 allocation",
      isTRUE(all.equal(sel$projected_full_run_batch[sel$model == "mock-good"],
                       sum(read_csv(file.path(repo, "config", "allocation_full_run_20261206.csv"), show_col_types = FALSE)$n_cap1000) * (6000 * 0.1 + 400 * 0.5) / 1e6)))
check("metrics: relevance, topics, targets, emotion, valence, arousal, flags",
      all(c("relevant_mcc", "topics_micro_f1", "topics_macro_f1", "targets_micro_f1", "emotion_kappa", "emotion_targets_micro_f1",
            "valence_band_exact", "arousal_band_within_one", "seeks_information_f1") %in% names(bym)))
check("targets copied by every mock: targets F1 = 1", all(abs(bym$targets_micro_f1[bym$model == "mock-best"] - 1) < 1e-9))
check("consistency across runs reported", file.exists(file.path(d, "consistency.csv")) && file.exists(file.path(d, "pareto.png")))

# 3. Resume: no new calls; rescoring without calls
raw <- list.files(file.path(tmp, "outputs", "model_selection", "raw"), "jsonl$", recursive = TRUE, full.names = TRUE)
lines_before <- sum(vapply(raw, function(f) length(readLines(f)), 0L))
Sys.sleep(1.1); run("--only", "mock-best", "mock-good", "mock-poor", "--iterations", "2")
check("rerun: every text already answered, nothing called again", sum(vapply(raw, function(f) length(readLines(f)), 0L)) == lines_before)
Sys.sleep(1.1); run("--only", "mock-best", "mock-good", "--iterations", "2", "--score-only", "--threshold", "0.9")
sel2 <- read_csv(file.path(latest(), "selection.csv"), show_col_types = FALSE)
check("--score-only with another threshold: mock-best chosen at 0.9", identical(sel2$model[sel2$chosen], "mock-best"))

# 4. Models code the sample before the hand coding is done, then score once coded, without new calls
uncoded <- coding; uncoded[, 9:ncol(uncoded)] <- NA                 # the coding columns blank, as 20 writes them
write_csv(uncoded, file.path(tmp, "hand_sample.csv"), na = "")
run_sample <- function(...) system2(file.path(R.home("bin"), "Rscript"), c(file.path(repo, "scripts", "21_model_selection.R"),
  "--config", cfg, ...), stdout = TRUE, stderr = TRUE, env = "LC_ALL=C.UTF-8")
check("--coded and --sample together are refused", !is.null(attr(suppressWarnings(run_sample("--coded", coded, "--sample", coded)), "status")))
out <- run_sample("--sample", file.path(tmp, "hand_sample.csv"), "--only", "mock-new", "--iterations", "2",
                  "--models", file.path(tmp, "models2.csv"))
raw_new <- list.files(file.path(tmp, "outputs", "model_selection", "raw"), "jsonl$", recursive = TRUE, full.names = TRUE)
raw_new <- raw_new[grepl("mock-new", raw_new)]
check("before coding: every text answered (2 runs x 40), nothing scored",
      any(grepl("No hand codes yet", out)) && sum(vapply(raw_new, function(f) length(readLines(f)), 0L)) == 80)
n_before <- sum(vapply(raw_new, function(f) length(readLines(f)), 0L))
Sys.sleep(1.1)
out <- run("--only", "mock-new", "--iterations", "2", "--score-only", "--models", file.path(tmp, "models2.csv"))
sel3 <- read_csv(file.path(latest(), "selection.csv"), show_col_types = FALSE)
check("after coding: --score-only scores the saved responses, no new calls",
      identical(sel3$model, "mock-new") && sum(vapply(raw_new, function(f) length(readLines(f)), 0L)) == n_before)

# 5. Hand codes in the pre-6 Dec band labels (very low ... very high, neutral in the middle) score the same
old <- coding
old$valence_1 <- c(`very negative` = "very low", negative = "low", neutral = "neutral", positive = "high",
                   `very positive` = "very high")[coding$valence_1]
old$arousal[old$arousal %in% "moderate"] <- "neutral"
coded_old <- file.path(tmp, "hand_coding_old_labels.xlsx"); write.xlsx(list(coding = old), coded_old)
Sys.sleep(1.1)
run_sample("--coded", coded, "--models", file.path(tmp, "models.csv"), "--only", "mock-good", "--iterations", "2", "--score-only")
m_new <- read_csv(file.path(latest(), "metrics_by_model.csv"), show_col_types = FALSE)
Sys.sleep(1.1)
out_old <- run_sample("--coded", coded_old, "--models", file.path(tmp, "models.csv"), "--only", "mock-good", "--iterations", "2", "--score-only")
m_old <- read_csv(file.path(latest(), "metrics_by_model.csv"), show_col_types = FALSE)
cols <- c("valence_band_exact", "valence_band_within_one", "arousal_band_exact", "arousal_band_within_one")
check("old and new band labels give the same valence and arousal agreement, without warnings",
      isTRUE(all.equal(m_new[cols], m_old[cols])) && all(!is.na(unlist(m_new[cols]))) && !any(grepl("not in the codebook", out_old)))
bad <- coding; bad$arousal[1:2] <- "medium"
coded_bad <- file.path(tmp, "hand_coding_bad.xlsx"); write.xlsx(list(coding = bad), coded_bad)
Sys.sleep(1.1)
out_bad <- run_sample("--coded", coded_bad, "--models", file.path(tmp, "models.csv"), "--only", "mock-good", "--iterations", "2", "--score-only")
check("an unknown band label is named in a warning", any(grepl("arousal: label\\(s\\) not in the codebook, left out: medium", out_bad)))

# 6. A model whose every call fails (a wrong model name, say): scoring still runs, the failure is reported
write_csv(bind_rows(models[2, ], mutate(models[2, ], model = "mock-broken", api_model = "mock-fail")), file.path(tmp, "models3.csv"))
Sys.sleep(1.1)
out_f <- run_sample("--coded", coded, "--models", file.path(tmp, "models3.csv"), "--iterations", "2")
ok_run <- is.null(attr(out_f, "status"))
if (!ok_run) cat(out_f, sep = "\n")
sel4 <- if (ok_run) read_csv(file.path(latest(), "selection.csv"), show_col_types = FALSE) else NULL
fl <- if (ok_run) read_csv(file.path(latest(), "failures.csv"), show_col_types = FALSE) else NULL
check("every call failing for one model: scoring completes, failures count as misses (score 0), not chosen, the other chosen",
      ok_run && sel4$score[sel4$model == "mock-broken"] == 0 && is.na(sel4$cost_per_text[sel4$model == "mock-broken"]) &&
        !sel4$chosen[sel4$model == "mock-broken"] && !sel4$pareto_frontier[sel4$model == "mock-broken"] &&
        identical(sel4$model[sel4$chosen], "mock-good"))
check("invalid_or_failed counts every failed text (40), answered none",
      ok_run && sel4$invalid_or_failed[sel4$model == "mock-broken"] == 40 && sel4$invalid_or_failed[sel4$model == "mock-good"] == 0)
check("failures reported: 40 failed calls per run, with the error",
      ok_run && all(fl$failed_calls[fl$model == "mock-broken"] == 40) && nrow(fl[fl$model == "mock-broken", ]) == 2 &&
        all(grepl("does not exist", fl$top_error[fl$model == "mock-broken"])) && any(grepl("without a usable answer", out_f)))

# 7. Hand-coded texts the models never saw (coded on another sample): named as not sent, counted as misses
extra <- coding[1:5, ]; extra$id <- sprintf("t1_new%02d", 1:5); extra$row <- 41:45
coded_extra <- file.path(tmp, "hand_coding_extra.xlsx"); write.xlsx(list(coding = rbind(coding, extra)), coded_extra)
Sys.sleep(1.1)
out_x <- run_sample("--coded", coded_extra, "--models", file.path(tmp, "models.csv"), "--only", "mock-good", "--iterations", "2", "--score-only")
fx <- read_csv(file.path(latest(), "failures.csv"), show_col_types = FALSE)
sx <- read_csv(file.path(latest(), "selection.csv"), show_col_types = FALSE)
check("--score-only: 5 texts never sent are reported per run and counted as failed",
      nrow(fx) == 2 && all(fx$not_sent == 5) && all(fx$failed_calls == 0) && sx$invalid_or_failed == 5 &&
        any(grepl("texts not yet sent", out_x)))

# 8. Responses saved under work_root before 6 Dec are copied to outputs/ and not sent again
tmp2 <- file.path(tmp, "moved"); dir.create(file.path(tmp2, "work", "model_selection"), recursive = TRUE)
file.copy(file.path(tmp, "outputs", "model_selection", "raw"), file.path(tmp2, "work", "model_selection"), recursive = TRUE)
cfg2 <- file.path(tmp2, "paths.yaml")
writeLines(c(sprintf('work_root: "%s"', file.path(tmp2, "work")), sprintf('outputs_root: "%s"', file.path(tmp2, "outputs"))), cfg2)
out_m <- system2(file.path(R.home("bin"), "Rscript"), c(file.path(repo, "scripts", "21_model_selection.R"), "--config", cfg2,
                 "--coded", coded, "--models", file.path(tmp, "models.csv"), "--only", "mock-good", "--iterations", "2"),
                 stdout = TRUE, stderr = TRUE, env = "LC_ALL=C.UTF-8")
new_raw <- list.files(file.path(tmp2, "outputs", "model_selection", "raw"), "jsonl$", recursive = TRUE, full.names = TRUE)
old_raw <- list.files(file.path(tmp2, "work", "model_selection", "raw"), "jsonl$", recursive = TRUE, full.names = TRUE)
runs2 <- grep("/[0-9]{8}_[0-9]{6}$", list.dirs(file.path(tmp2, "outputs", "model_selection"), recursive = FALSE), value = TRUE)
check("old responses copied to outputs/ (originals kept), nothing sent again, the run written to outputs/",
      any(grepl("Copied [0-9]+ saved response file", out_m)) && length(old_raw) > 0 && length(new_raw) == length(old_raw) &&
        identical(unname(tools::md5sum(sort(new_raw))), unname(tools::md5sum(sort(old_raw)))) && length(runs2) == 1 &&
        nrow(read_csv(file.path(runs2, "failures.csv"), show_col_types = FALSE)) == 0)

# 9. Codebook v2 and the no-reasoning variant (as 22 and 23 use them)
Sys.sleep(1.1)
run_sample("--coded", coded, "--models", file.path(tmp, "models.csv"), "--codebook", "v2", "--no-reasoning", "--dry-run")
o2 <- body("openai-x")
sch <- o2$response_format$json_schema
check("--codebook v2 --no-reasoning: the v2 no-reasoning prompt and schema (25 topics, no reasoning fields)",
      sch$name == "reddit_ai_coding_v2_no_reasoning" && !grepl('"reasoning"', toJSON(sch$schema, auto_unbox = TRUE)) &&
        length(sch$schema$properties$topics$anyOf[[1]]$properties$labels$items$enum) == 25 &&
        grepl("Coding and AI development", o2$messages[[1]]$content) && !grepl("brief reasoning", o2$messages[[1]]$content))
Sys.sleep(1.1)
out_v2 <- run_sample("--coded", coded, "--models", file.path(tmp, "models.csv"), "--only", "mock-good", "--iterations", "1",
                     "--codebook", "v2", "--label", "round2")
ri2 <- fromJSON(file.path(latest(), "run_info.json"))
check("--codebook v2 --label: run folder named, run_info records the v2 files, v1-only hand codes noted",
      grepl("_round2$", latest()) && ri2$codebook == "config/codebook_v2.csv" && ri2$prompt == "docs/llm/LLM_Prompt_v2.md" &&
        isTRUE(ri2$reasoning) && any(grepl("hand codes not in config/codebook_v2.csv", out_v2)))

# 10. 06: both variants through 05, then the side-by-side table
v2 <- coding
for (c_ in c("topic_1", "topic_2", "topic_3"))
  v2[[c_]][v2[[c_]] %in% c("using_chatbots", "claude_coding", "bots_social_media", "video_music_games")] <- "working_with_ai"
for (c_ in c("target_1", "target_2", "target_3", "emotion_target_1", "emotion_target_2")) v2[[c_]][v2[[c_]] %in% "employers"] <- "businesses_non_ai"
coded_v2 <- file.path(tmp, "hand_coding_revised.xlsx"); write.xlsx(list(coding = v2), coded_v2)
Sys.sleep(1.1)
out6 <- system2(file.path(R.home("bin"), "Rscript"), c(file.path(repo, "scripts", "22_model_selection_round_2.R"),
                "--config", cfg, "--coded", coded_v2, "--models", file.path(tmp, "models.csv"), "--only", "mock-good", "mock-best",
                "--iterations", "1"), stdout = TRUE, stderr = TRUE, env = "LC_ALL=C.UTF-8")
ms <- file.path(tmp, "outputs", "model_selection")
cmp_f <- tail(sort(list.files(ms, "_round2_comparison\\.csv$", full.names = TRUE)), 1)
cmp <- if (length(cmp_f)) read.csv(cmp_f) else NULL
check("22: two 21 runs (with and without reasoning), no unknown codes, and the comparison table",
      is.null(attr(out6, "status")) && any(grepl("_round2$", list.dirs(ms, recursive = FALSE))) &&
        any(grepl("_round2_no_reasoning$", list.dirs(ms, recursive = FALSE))) && !any(grepl("hand codes not in", out6)) &&
        !is.null(cmp) && setequal(cmp$model, c("mock-good", "mock-best")) && all(!is.na(cmp$score_no_reasoning)))
check("22 refuses options it sets itself", !is.null(attr(suppressWarnings(system2(file.path(R.home("bin"), "Rscript"),
  c(file.path(repo, "scripts", "22_model_selection_round_2.R"), "--codebook", "v1"), stdout = TRUE, stderr = TRUE)), "status")))

cat(if (fails) sprintf("%d test(s) failed\n", fails) else "All tests passed.\n")
quit(status = if (fails) 1 else 0)
