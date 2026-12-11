# Tests for scripts/01_issue_counts.R on small fake data (no drive, no real texts).
#   Rscript tests/test_issue_counts.R        from the repo folder
#   (set ISSUE_TEST_DIR to a folder to keep the fake data and outputs for a look)
# Builds a fake reddit-ai-politicization working folder, runs the script twice (--scope whole and keywords), and
# checks the counts against values worked out by hand.

suppressPackageStartupMessages({ library(arrow); library(readr); library(dplyr); library(jsonlite) })

repo <- normalizePath(if (file.exists("scripts/01_issue_counts.R")) "." else "..")
tmp <- Sys.getenv("ISSUE_TEST_DIR", file.path(tempdir(), "issue_counts_test"))   # set it to keep the outputs
unlink(tmp, recursive = TRUE)
src <- file.path(tmp, "source"); work <- file.path(tmp, "work"); outs <- file.path(tmp, "outputs")
dir.create(file.path(src, "ai_texts"), recursive = TRUE)
dir.create(file.path(src, "bots", "latest"), recursive = TRUE)

# r/antiai (an AI community, extracted whole): 5 posts, 2 of them keyword matches; one is a bot template
write_parquet(tibble(
  id = c("t3_a1", "t3_a2", "t3_a3", "t3_a4", "t3_a5"),
  month = c("2026-01", "2026-01", "2026-02", "2026-02", "2026-02"),
  ai = c(TRUE, FALSE, TRUE, FALSE, FALSE),
  text = c("AI will take all the jobs and the data center raised my electric bill",   # labor, data centers
           "my teacher caught a student cheating with this thing",                      # education (not a match)
           "I got banned from that sub lol",                                            # nothing ("banned from")
           "clankers everywhere, I'm so tired",                                         # slurs (not a match)
           "I am a bot, this action was performed automatically")),                     # bot: left out
  file.path(src, "ai_texts", "antiai_submissions.parquet"))
write_json(list(scope = "whole"), file.path(src, "ai_texts", "antiai.json"), auto_unbox = TRUE)
write_parquet(tibble(id = "t3_a5"), file.path(src, "bots", "latest", "bot_ids.parquet"))

# r/Conservative (not an AI community): keyword matches only, even under --scope whole
write_parquet(tibble(
  id = c("t1_c1", "t1_c2", "t1_c3"),
  month = c("2026-03", "2026-03", "2026-03"),
  ai = c(TRUE, TRUE, FALSE),
  text = c("Trump's AI executive order on regulation", "ChatGPT told me the answer", "not about AI at all, Trump")),
  file.path(src, "ai_texts", "conservative_comments.parquet"))

cfg <- file.path(tmp, "paths.yaml")
writeLines(c(paste0('source_root: "', src, '"'), paste0('work_root: "', work, '"'), paste0('outputs_root: "', outs, '"')), cfg)

run <- function(...) {
  status <- system2(file.path(R.home("bin"), "Rscript"),
                    c(file.path(repo, "scripts", "01_issue_counts.R"), "--config", cfg,
                      "--subreddits", "antiai", "Conservative", ...), stdout = TRUE, stderr = TRUE)
  if (!is.null(attr(status, "status"))) { cat(status, sep = "\n"); stop("script failed") }
  read_csv(file.path(work, "issue_counts", "latest", "issue_monthly.csv"), show_col_types = FALSE)
}
get <- function(m, sub, iss, col = "posts") {
  v <- m |> filter(subreddit == sub, issue == iss) |> pull(!!col) |> sum()
  if (length(v)) v else 0
}
fails <- 0
check <- function(label, got, want) {
  ok <- if (is.numeric(want)) isTRUE(all.equal(as.numeric(got), want)) else identical(got, want)
  cat(if (ok) "ok  " else "FAIL", label, "got", got, "want", want, "\n")
  if (!ok) fails <<- fails + 1
}

m <- run()                                   # --scope whole (default)
check("whole: r/antiai texts (bot left out)", get(m, "antiai", "(all texts)"), 4)
check("whole: labor_automation", get(m, "antiai", "labor_automation"), 1)
check("whole: data_centers", get(m, "antiai", "data_centers"), 1)
check("whole: education (not a keyword match, counted under whole)", get(m, "antiai", "education"), 1)
check("whole: anti_ai_slurs", get(m, "antiai", "anti_ai_slurs"), 1)
check("whole: 'banned from that sub' is not law_regulation", get(m, "antiai", "law_regulation"), 0)
check("whole: no category", get(m, "antiai", "(no category)"), 1)
check("r/Conservative stays at keyword matches", get(m, "Conservative", "(all texts)", "comments"), 2)
check("r/Conservative national_politics", get(m, "Conservative", "national_politics", "comments"), 1)
check("r/Conservative law_regulation", get(m, "Conservative", "law_regulation", "comments"), 1)
check("r/Conservative using_ai", get(m, "Conservative", "using_ai", "comments"), 1)
check("scope: r/antiai whole", unique(m$scope[m$subreddit == "antiai"]), "whole")
check("scope: r/Conservative keywords", unique(m$scope[m$subreddit == "Conservative"]), "keywords")

flags <- read_parquet(list.files(file.path(work, "issue_counts", "runs"), "antiai_submissions.parquet",
                                 recursive = TRUE, full.names = TRUE)[1])
check("flag file rows (bot left out)", nrow(flags), 4)
check("flag file has no text", "text" %in% names(flags), FALSE)
smp <- read_csv(file.path(work, "issue_counts", "latest", "issue_sample.csv"), show_col_types = FALSE)
check("sample has every category that matched", length(unique(smp$issue)), 7)

Sys.sleep(1.1)                               # a new run folder
m <- run("--scope", "keywords")
check("keywords: r/antiai keyword matches only", get(m, "antiai", "(all texts)"), 2)
check("keywords: education not counted", get(m, "antiai", "education"), 0)

cat(if (fails) sprintf("%d test(s) failed\n", fails) else "All tests passed.\n")
quit(status = if (fails) 1 else 0)
