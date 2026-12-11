# Tests for scripts/19_lda.R on small fake data (no drive, no real texts).
#   Rscript tests/test_lda.R        from the repo folder
# Writes a fake 09_topics.py sample with four planted themes and a fake BERTopic doc_topics.parquet, runs the LDA
# (--quick, k = 4), and checks that it finds the themes, compares with BERTopic and keeps texts on the laptop.

suppressPackageStartupMessages({ library(arrow); library(readr); library(dplyr); library(jsonlite) })

# Windows: temporary paths with forward slashes (they are written into YAML, where a backslash starts an escape),
# every argument to Rscript quoted (the repo path has spaces and commas), and no `env` (system2 sets it only on Unix)
tempdir <- function(...) chartr("\\", "/", base::tempdir(...))
system2 <- function(command, args = character(), ..., env = character())
  base::system2(command, shQuote(args), ..., env = if (.Platform$OS.type == "windows") character() else env)
repo <- normalizePath(if (file.exists("scripts/19_lda.R")) "." else "..")
tmp <- Sys.getenv("LDA_TEST_DIR", file.path(tempdir(), "lda_test"))
unlink(tmp, recursive = TRUE)
latest <- file.path(tmp, "work", "topics", "latest", "all")
dir.create(file.path(latest, "sample"), recursive = TRUE)

set.seed(1)
themes <- list(c("layoff", "hire", "job", "market", "entry", "level", "worker", "resume", "interview", "salary"),
               c("data", "center", "electricity", "bill", "grid", "water", "county", "zoning", "tax", "noise"),
               c("artist", "art", "theft", "copyright", "illustration", "style", "stolen", "commission", "drawing"),
               c("chatgpt", "code", "email", "summarize", "answer", "prompt", "homework", "essay", "write"))
n <- 800
theme <- rep(1:4, length.out = n)
tok <- vapply(theme, function(t) paste(sample(themes[[t]], 30, replace = TRUE), collapse = " "), character(1))
tok[5] <- "zz"                                       # one rare word only: empty after trimming, so dropped
sample_texts <- tibble(
  id = paste0("t1_", seq_len(n)), subreddit = rep(c("antiai", "Conservative"), each = n / 2),
  category = rep(c("AI communities", "Politics: partisan"), each = n / 2), kind = "comments",
  month = rep(c("2023-06", "2025-04"), length.out = n), period = rep(c("Dec 2022-2024", "2025"), length.out = n),
  half = 0L, ai = TRUE, has_issue = TRUE, general_only = FALSE, words = 30L,
  in_per_subreddit = TRUE, in_pooled = seq_len(n) <= 700,           # 700 pooled documents
  text_clean = paste("Some text about", tok), text_label = tok, tokens = tok)
write_parquet(sample_texts, file.path(latest, "sample", "sample_texts.parquet"))
# A fake BERTopic result: the planted theme, relabelled (0-3), for the pooled model
write_parquet(tibble(model = "pooled", id = sample_texts$id[sample_texts$in_pooled],
                     topic = (theme[sample_texts$in_pooled] + 1) %% 4, topic_k4 = (theme[sample_texts$in_pooled] + 1) %% 4),
              file.path(latest, "doc_topics.parquet"))

cfg <- file.path(tmp, "paths.yaml")
writeLines(c(paste0('work_root: "', file.path(tmp, "work"), '"'), paste0('outputs_root: "', file.path(tmp, "outputs"), '"')), cfg)
out <- system2(file.path(R.home("bin"), "Rscript"),
               c(file.path(repo, "scripts", "19_lda.R"), "--config", cfg, "--k", "4", "--quick"),
               stdout = TRUE, stderr = TRUE)
if (!is.null(attr(out, "status"))) { cat(out, sep = "\n"); stop("19_lda.R failed") }

fails <- 0
check <- function(label, ok) { cat(if (isTRUE(ok)) "ok  " else "FAIL", label, "\n"); if (!isTRUE(ok)) fails <<- fails + 1 }
res <- file.path(tmp, "work", "lda", "latest", "all_k4")
info <- fromJSON(file.path(res, "run_info.json"))
topics <- read_csv(file.path(res, "topics.csv"), show_col_types = FALSE)
dt <- read_parquet(file.path(res, "doc_topics.parquet"))
check("pooled documents only, the empty one dropped", info$documents == 699 && info$empty_documents_dropped == 1)
check("k topics, shares add to 1", nrow(topics) == 4 && abs(sum(topics$share_documents) - 1) < 1e-3)
check("settings recorded (alpha = 5 / k, Gibbs, seed 100)",
      info$settings$alpha == 1.25 && info$settings$method == "Gibbs" && info$settings$seed == 100)
truth <- theme[match(dt$id, sample_texts$id)]
check("LDA finds the four planted themes", info$agreement_with_bertopic$ari > 0.9)
check("each LDA topic matches one theme", all(tapply(truth, dt$topic, function(x) max(table(x)) / length(x)) > 0.9))
cmp <- read_csv(file.path(res, "compare_bertopic.csv"), show_col_types = FALSE)
check("comparison with BERTopic: one best match per LDA topic", sum(cmp$best_match) == 4)
sh <- read_csv(file.path(res, "shares.csv"), show_col_types = FALSE)
check("shares within each subreddit x period add to 1",
      all(abs(tapply(sh$share_documents, paste(sh$subreddit, sh$period), sum) - 1) < 1e-6))
check("examples to read: 10 per topic", nrow(read_csv(file.path(res, "examples.csv"), show_col_types = FALSE)) == 40)
check("texts stay on the laptop (no parquet in outputs/)",
      !length(list.files(file.path(tmp, "outputs"), "parquet$", recursive = TRUE)) &&
        file.exists(file.path(tmp, "outputs", "lda", "latest", "all_k4", "topics.csv")))

cat(if (fails) sprintf("%d test(s) failed\n", fails) else "All tests passed.\n")
quit(status = if (fails) 1 else 0)
