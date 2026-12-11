# Tests for scripts/23_full_classification.R and scripts/batch.R, without network or keys.
#   Rscript tests/test_full_classification.R        from the repo folder (set FULL_TEST_DIR to keep the outputs)
# 1. The batch request line for each provider: the tested request (prompt, text, schema without reasoning).
# 2. Reading each provider's results format (answers, errors, tokens).
# 3. A full run with the mock provider: pilot first, then batches up to --max-active; every text collected and
#    parsed; outputs; --status sends nothing; --retry-failed sends only the texts without a valid answer.
# 4. A pilot below the valid share stops the run before anything else is sent.
# 5. The full draw by the allocation (fake data), and --dry-run writes the first batch without sending it.

suppressPackageStartupMessages({ library(arrow); library(readr); library(dplyr); library(jsonlite); library(httr2) })
# Windows: temporary paths with forward slashes (they are written into YAML, where a backslash starts an escape),
# every argument to Rscript quoted (the repo path has spaces and commas), and no `env` (system2 sets it only on Unix)
tempdir <- function(...) chartr("\\", "/", base::tempdir(...))
system2 <- function(command, args = character(), ..., env = character())
  base::system2(command, shQuote(args), ..., env = if (.Platform$OS.type == "windows") character() else env)
repo <- normalizePath(if (file.exists("scripts/23_full_classification.R")) "." else "..")
for (s in c("helpers.R", "sampling.R", "llm.R", "batch.R")) source(file.path(repo, "scripts", s))
fails <- 0
check <- function(label, ok) { cat(if (isTRUE(ok)) "ok  " else "FAIL", label, "\n"); if (!isTRUE(ok)) fails <<- fails + 1 }
tmp <- Sys.getenv("FULL_TEST_DIR", file.path(tempdir(), "full_test"))
unlink(tmp, recursive = TRUE); dir.create(tmp, recursive = TRUE)

# --------------------------------------------------------------------------- 1. request lines
spec <- load_coding_spec(repo, "v2", reasoning = FALSE)
client <- make_llm_client(repo, spec)
bc <- make_batch_client(repo, spec, client)
mrow <- function(provider, api) list(model = "x", provider = provider, api_model = api, reasoning_effort = "", temperature = "",
                                     max_tokens = "4000")
it <- tibble(id = "t1_abc", subreddit = "antiai", kind = "comment", title = NA_character_, text = "AI art is theft")
o <- fromJSON(bc$line(mrow("openai", "gpt-6-luna"), it), simplifyVector = FALSE)
a <- fromJSON(bc$line(mrow("anthropic", "claude-haiku-5-5"), it), simplifyVector = FALSE)
g <- fromJSON(bc$line(mrow("gemini", "gemini-3.1-flash-lite"), it), simplifyVector = FALSE)
no_reason <- function(x) !grepl('"reasoning"', toJSON(x, auto_unbox = TRUE))       # as a field (the name says _no_reasoning)
check("OpenAI line: custom_id, POST /v1/chat/completions, the v2 no-reasoning schema, the prompt and the text",
      o$custom_id == "t1_abc" && o$method == "POST" && o$url == "/v1/chat/completions" &&
        o$body$response_format$json_schema$name == "reddit_ai_coding_v2_no_reasoning" &&
        no_reason(o$body$response_format) && o$body$messages[[1]]$content == spec$prompt &&
        fromJSON(o$body$messages[[2]]$content)$subreddit == "antiai")
check("Anthropic line: custom_id and params (the Messages request with output_config and the cached prompt)",
      a$custom_id == "t1_abc" && a$params$model == "claude-haiku-5-5" && a$params$output_config$format$type == "json_schema" &&
        a$params$system[[1]]$cache_control$type == "ephemeral" && no_reason(a$params$output_config))
check("Gemini line: key and a native request (systemInstruction, contents, responseJsonSchema)",
      g$key == "t1_abc" && g$request$systemInstruction$parts[[1]]$text == spec$prompt &&
        fromJSON(g$request$contents[[1]]$parts[[1]]$text)$text == "AI art is theft" &&
        g$request$generationConfig$responseMimeType == "application/json" &&
        length(g$request$generationConfig$responseJsonSchema$properties$topics$anyOf[[1]]$properties$labels$items$enum) == 25 &&
        no_reason(g$request$generationConfig$responseJsonSchema) && is.null(g$request$generationConfig$responseJsonSchema$properties$arousal$anyOf[[1]]$properties$value$minimum))
check("no API key in any line", !any(grepl("Bearer|x-api-key|sk-", c(bc$line(mrow("openai", "a"), it), bc$line(mrow("gemini", "b"), it)))))

# --------------------------------------------------------------------------- 2. results formats
ans <- mock_answer("AI text")
res_file <- function(lines) { f <- tempfile(fileext = ".jsonl"); writeLines(lines, f); f }
J <- function(x) as.character(toJSON(x, auto_unbox = TRUE, null = "null"))
o_ok <- list(id = "b1", custom_id = "t1_a", response = list(status_code = 200, body = list(
  choices = list(list(message = list(content = ans), finish_reason = "stop")),
  usage = list(prompt_tokens = 6000, completion_tokens = 120, prompt_tokens_details = list(cached_tokens = 5000)))))
o_err <- list(id = "b2", custom_id = "t1_b", response = NULL, error = list(code = "batch_expired", message = "expired"))
ro <- bc$read_results(mrow("openai", "a"), res_file(c(J(o_ok), J(o_err))))
a_msg <- list(content = list(list(type = "text", text = ans)), stop_reason = "end_turn",
              usage = list(input_tokens = 100, cache_read_input_tokens = 5900, output_tokens = 110))
a_ok <- list(custom_id = "t1_a", result = list(type = "succeeded", message = a_msg))
a_err <- list(custom_id = "t1_b", result = list(type = "errored", error = list(type = "error", error = list(message = "overloaded"))))
ra <- bc$read_results(mrow("anthropic", "a"), res_file(c(J(a_ok), J(a_err))))
g_resp <- list(candidates = list(list(content = list(parts = list(list(text = "thinking", thought = TRUE), list(text = ans))),
                                      finishReason = "STOP")),
               usageMetadata = list(promptTokenCount = 6000, candidatesTokenCount = 100, thoughtsTokenCount = 20,
                                    cachedContentTokenCount = 4000))
g_ok <- list(key = "t1_a", response = g_resp)
g_err <- list(key = "t1_b", error = list(code = 400, message = "bad request"))
rg <- bc$read_results(mrow("gemini", "a"), res_file(c(J(g_ok), J(g_err))))
check("OpenAI results: the answer, tokens (cached), and an expired request as an error",
      identical(ro$ok, c(TRUE, FALSE)) && ro$content[1] == ans && ro$cached_tokens[1] == 5000 && ro$error[2] == "expired")
check("Anthropic results: text blocks, input incl. cache reads, an errored request",
      identical(ra$ok, c(TRUE, FALSE)) && ra$content[1] == ans && ra$input_tokens[1] == 6000 && ra$error[2] == "overloaded")
check("Gemini results: the answer without thought parts, output incl. thinking tokens, an error line",
      identical(rg$ok, c(TRUE, FALSE)) && rg$content[1] == ans && rg$output_tokens[1] == 120 && rg$error[2] == "bad request" &&
        identical(rg$id, c("t1_a", "t1_b")))

# --------------------------------------------------------------------------- 3. a full run (mock provider)
models <- tibble(model = c("mock-batch", "mock-batch2", "gemini-x"), provider = c("mock", "mock", "gemini"),
                 api_model = c("mock", "mock", "gemini-3.1-flash-lite"), input_per_m = "0.25", output_per_m = "1.5",
                 batch_input_per_m = "0.125", batch_output_per_m = "0.75", reasoning_effort = "", temperature = "",
                 max_tokens = "4000", include = "yes", notes = "")
write_csv(models, file.path(tmp, "models.csv"))
settings <- file.path(tmp, "full_run.yaml")
writeLines(c("model: mock-batch", "codebook: v2", "reasoning: false", "cap: 1000", "seed: 7"), settings)
cfg <- file.path(tmp, "paths.yaml")
writeLines(c(sprintf('work_root: "%s"', file.path(tmp, "source")), sprintf('outputs_root: "%s"', file.path(tmp, "outputs"))), cfg)
n <- 47
smp <- tibble(id = sprintf("t1_s%02d", 1:n), subreddit = "antiai", kind = ifelse(1:n %% 4 == 0, "post", "comment"),
              title = ifelse(1:n %% 4 == 0, "A title", NA), text = paste("AI text number", 1:n, ifelse(1:n %% 3 == 0, "why?", "")))
smp$text[c(20, 30)] <- paste(smp$text[c(20, 30)], "[notai]")
smp$text[45:47] <- paste(smp$text[45:47], "[fail]")
write_csv(smp, file.path(tmp, "sample.csv"), na = "")
run07 <- function(...) system2(file.path(R.home("bin"), "Rscript"), c(file.path(repo, "scripts", "23_full_classification.R"),
  "--config", cfg, "--settings", settings, "--models", file.path(tmp, "models.csv"), ...), stdout = TRUE, stderr = TRUE,
  env = "LC_ALL=C.UTF-8")
out <- run07("--sample", file.path(tmp, "sample.csv"), "--yes", "--poll", "0", "--pilot", "5", "--batch-size", "10",
             "--max-active", "2")
if (!is.null(attr(out, "status"))) cat(out, sep = "\n")
rd <- file.path(tmp, "outputs", "full_run", "mock-batch_v2_no_reasoning")
st <- fromJSON(file.path(rd, "state.json"), simplifyVector = FALSE)
cls <- read_csv(file.path(rd, "classifications.csv"), show_col_types = FALSE)
ch <- read_csv(file.path(rd, "chunks.csv"), show_col_types = FALSE)
check("run finished: a pilot of 5 and batches of 10, every batch collected",
      is.null(attr(out, "status")) && identical(vapply(st$chunks, function(k) k$chunk, ""), c("pilot", sprintf("b%03d", 1:5))) &&
        all(vapply(st$chunks, function(k) k$status, "") == "collected") && sum(ch$chunk == "pilot") == 5 &&
        identical(ch$id[ch$chunk == "pilot"], smp$id[1:5]) && isTRUE(st$pilot_passed))
check("pilot submitted alone first; then at most 2 batches at a time",
      grep("pilot: 5 texts submitted", out)[1] < grep("b001: 10 texts submitted", out)[1] &&
        any(grepl("Pilot: 5 of 5 answers valid", out)) &&
        all(vapply(split(out, cumsum(grepl("checking$", out))), function(x) sum(grepl("texts submitted", x)), 0) <= 2))
check("classifications: one row per text; 44 valid, 3 not JSON, 2 not about AI",
      nrow(cls) == n && sum(cls$valid) == 44 && sum(!cls$valid) == 3 && all(grepl("not JSON", cls$problems[45:47])) &&
        sum(cls$relevant %in% FALSE) == 2 && all(cls$topics[cls$relevant %in% TRUE & cls$valid] == "ai_art; labor_automation"))
tg <- read_csv(file.path(rd, "targets.csv"), show_col_types = FALSE)
tp <- read_csv(file.path(rd, "topics.csv"), show_col_types = FALSE)
check("targets.csv and topics.csv: two per coded text, with valence and other_name",
      nrow(tg) == 84 && nrow(tp) == 84 && all(tg$valence[tg$target == "ai_technology"] == -0.6) &&
        all(tg$other_name[tg$target == "other"] == "teachers") && file.exists(file.path(rd, "classifications.parquet")))
ri <- fromJSON(file.path(rd, "run_info.json"))
check("run_info: counts, tokens, cost at batch prices, the no-reasoning prompt",
      ri$texts == n && ri$valid == 44 && ri$input_tokens == 6000 * n && ri$prompt == "docs/llm/LLM_Prompt_v2_no_reasoning.md" &&
        abs(ri$cost_at_batch_prices - (6000 * n * 0.125 + 150 * n * 0.75) / 1e6) < 0.01)
check("the request files hold no reasoning instruction (the prompt sent is the no-reasoning one)",
      !grepl("brief reasoning", paste(readLines(file.path(repo, ri$prompt)), collapse = " ")))

out_s <- run07("--status")
st2 <- fromJSON(file.path(rd, "state.json"), simplifyVector = FALSE)
check("--status: nothing submitted, nothing changed", !any(grepl("submitted", out_s)) && length(st2$chunks) == 6 &&
        any(grepl("6 collected", out_s)))
out_r <- run07("--retry-failed", "--poll", "0", "--batch-size", "10")
st3 <- fromJSON(file.path(rd, "state.json"), simplifyVector = FALSE)
ch3 <- read_csv(file.path(rd, "chunks.csv"), show_col_types = FALSE)
check("--retry-failed: only the 3 texts without a valid answer, in batch r01_001, collected",
      any(grepl("3 text\\(s\\) without a valid answer go into 1 new batch", out_r)) &&
        identical(sort(ch3$id[ch3$chunk == "r01_001"]), smp$id[45:47]) && st3$chunks[[7]]$status == "collected" &&
        !any(grepl("b00[0-9]: .*submitted", out_r)))
check("no Reddit text in the saved results of a real provider format (mock saves only the answers)",
      !any(grepl("AI text number", readLines(file.path(rd, "responses", "b001.jsonl")))))

# --------------------------------------------------------------------------- 4. the pilot gate
writeLines(c("model: mock-batch2", "codebook: v2", "reasoning: false"), settings)
smp2 <- smp; smp2$text[1:3] <- paste(smp2$text[1:3], "[fail]")
write_csv(smp2, file.path(tmp, "sample2.csv"), na = "")
out_p <- run07("--sample", file.path(tmp, "sample2.csv"), "--yes", "--poll", "0", "--pilot", "5", "--batch-size", "10")
st4 <- fromJSON(file.path(tmp, "outputs", "full_run", "mock-batch2_v2_no_reasoning", "state.json"), simplifyVector = FALSE)
check("pilot with 2 of 5 valid: stops, nothing else submitted",
      !is.null(attr(out_p, "status")) && any(grepl("Pilot below 95% valid", out_p)) &&
        all(vapply(st4$chunks[-1], function(k) k$status, "") == "pending") && st4$chunks[[1]]$status == "collected")

# --------------------------------------------------------------------------- 5. the full draw and --dry-run
texts <- file.path(tmp, "source", "ai_texts"); dir.create(texts, recursive = TRUE)
dir.create(file.path(tmp, "source", "bots", "latest"), recursive = TRUE)
set.seed(4)
words <- c("layoffs", "data", "center", "artists", "chatgpt", "jobs", "county", "prompt", "copyright", "grid", "model")
make <- function(prefix, nn, months, ai) {
  body <- vapply(seq_len(nn), function(i) paste("AI", paste(sample(words, 25, TRUE), collapse = " "), "number", i), "")
  body[seq(3, nn, 10)] <- "too short AI text"
  tibble(id = paste0(prefix, seq_len(nn)), month = rep(months, length.out = nn), ai = rep(ai, length.out = nn), text = body)
}
write_parquet(make("t1_aa", 300, c("2025-07", "2025-08", "2025-09"), c(TRUE, FALSE)), file.path(texts, "antiai_comments.parquet"))
write_json(list(scope = "whole"), file.path(texts, "antiai.json"), auto_unbox = TRUE)
write_parquet(make("t1_cc", 300, c("2025-03", "2025-06"), c(TRUE, TRUE, FALSE)), file.path(texts, "conservative_comments.parquet"))
write_parquet(tibble(id = c("t1_aa1")), file.path(tmp, "source", "bots", "latest", "bot_ids.parquet"))
alloc <- tibble(tier = c("focal", "focal"), group = c("antiai", "Conservative"), subreddit = c("antiai", "Conservative"),
                category = c("AI communities", "Politics: partisan"), kind = c("comments", "comments"),
                cell_unit = c("quarter", "period"), cell = c("2025Q3", "2025"), N = c(300, 300),
                n_cap400 = c(40, 40), n_cap1000 = c(60, 1000))
write_csv(alloc, file.path(tmp, "allocation.csv"))
writeLines(c("model: gemini-x", "codebook: v2", "reasoning: false", "cap: 1000", "seed: 11"), settings)
out_d <- run07("--allocation", file.path(tmp, "allocation.csv"), "--dry-run", "--pilot", "8")
gd <- file.path(tmp, "outputs", "full_run", "gemini-x_v2_no_reasoning")
sp <- read_parquet(file.path(gd, "sample.parquet")); cl <- read_csv(file.path(gd, "cells.csv"), show_col_types = FALSE)
dl <- readLines(file.path(gd, "dry_run_first_batch.jsonl"))
cc <- read_parquet(file.path(texts, "conservative_comments.parquet"))
cc <- cc[cc$ai & half_of(cc$id) == 1 & substr(cc$month, 1, 4) == "2025", ]     # not a whole AI community: keyword matches
eligible <- sum(n_words(clean_text(cc$text)) >= 20 & !duplicated(clean_text(cc$text)))
check("full draw: every cell's allocation (60), or all eligible texts when fewer (Conservative: 1,000 wanted)",
      is.null(attr(out_d, "status")) && cl$drawn[1] == 60 && cl$drawn[2] == eligible && eligible < 1000 &&
        nrow(sp) == sum(cl$drawn))
check("full draw: measurement half only, no duplicates, no short texts, cleaned",
      all(half_of(sp$id) == 1) && !anyDuplicated(sp$id) && all(n_words(sp$text) >= 20) && all(sp$month >= "2025-01"))
check("--dry-run: the pilot's 8 Gemini requests written, nothing sent, no state of submitted batches",
      length(dl) == 8 && all(vapply(dl, function(l) !is.null(fromJSON(l)$request$generationConfig), TRUE)) &&
        any(grepl("Nothing was sent", out_d)) &&
        all(vapply(fromJSON(file.path(gd, "state.json"), simplifyVector = FALSE)$chunks, function(k) k$status, "") == "pending"))
out_d2 <- run07("--allocation", file.path(tmp, "allocation.csv"), "--dry-run")
check("a second run reuses the saved sample (same texts)", any(grepl("saved; delete sample.parquet", out_d2)) &&
        identical(read_parquet(file.path(gd, "sample.parquet"))$id, sp$id))

cat(if (fails) sprintf("%d test(s) failed\n", fails) else "All tests passed.\n")
quit(status = if (fails) 1 else 0)
