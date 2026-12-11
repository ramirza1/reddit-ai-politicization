# Tests for scripts/helpers.R and scripts/20_hand_sample.R on small fake data.
#   Rscript tests/test_hand_sample.R        from the repo folder (set HAND_TEST_DIR to keep the outputs)
# 1. clean_text() and half_of() give the same results as 09_topics.py's clean() and half() (cases computed in Python).
# 2. The hand sample: the cells and sizes the allocation asks for, only measurement-half texts, keyword matches
#    outside the whole AI communities, the cell's months, no bot, short or duplicate texts, a coding sheet with dropdowns.

suppressPackageStartupMessages({ library(arrow); library(readr); library(dplyr); library(jsonlite) })
# Windows: temporary paths with forward slashes (they are written into YAML, where a backslash starts an escape),
# every argument to Rscript quoted (the repo path has spaces and commas), and no `env` (system2 sets it only on Unix)
tempdir <- function(...) chartr("\\", "/", base::tempdir(...))
system2 <- function(command, args = character(), ..., env = character())
  base::system2(command, shQuote(args), ..., env = if (.Platform$OS.type == "windows") character() else env)
repo <- normalizePath(if (file.exists("scripts/20_hand_sample.R")) "." else "..")
source(file.path(repo, "scripts", "helpers.R"))
fails <- 0
check <- function(label, ok) { cat(if (isTRUE(ok)) "ok  " else "FAIL", label, "\n"); if (!isTRUE(ok)) fails <<- fails + 1 }

# --------------------------------------------------------------------------- 1. ports of 09_topics.py
# Expected values from Python: m = 09_topics; m.clean(raw), m.half(ids)
py <- list(
  c("> quoted parent line\nMy reply about AI https://example.com/x?y=1 and www.site.org/page", "My reply about AI and"),
  c("Check [this link](https://a.b/c) and u/someone and /u/other_user but not abc/u/x", "Check this link and and but not abc/u/x"),
  c("**bold** _it_ ~~strike~~ `code` # header | table ^sup \\escaped", "bold it strike code header table sup escaped"),
  c("&amp;lt; is &lt; and &gt; and &quot;q&quot; &#39;s &#x27;x&#x27; &#8217; &nbsp;space&#x200B;zero",
    "&lt; is < and > and \"q\" 's 'x' ’ space zero"),
  c("line1\n   > indented quote\n&gt; html quote\nline4", "line1 line4"),
  c("&#0; &#xD800; &#99999999; bad entities", "� � � bad entities"))
got <- clean_text(vapply(py, `[`, "", 1))
check("clean_text() = 09's clean() on 6 tricky cases", identical(got, vapply(py, `[`, "", 2)))
check("half_of() = 09's half()", identical(half_of(c("t1_abc", "t3_xyz", "abc", "t1_kx82ab3")),
                                           as.integer(sapply(c("t1_abc", "t3_xyz", "abc", "t1_kx82ab3"), function(i)
                                             strtoi(substr(openssl::md5(i), 1, 7), 16) * 16 + strtoi(substr(openssl::md5(i), 8, 8), 16)) %% 2)))

# --------------------------------------------------------------------------- 2. the hand sample
tmp <- Sys.getenv("HAND_TEST_DIR", file.path(tempdir(), "hand_test"))
unlink(tmp, recursive = TRUE)
texts <- file.path(tmp, "work", "ai_texts"); dir.create(texts, recursive = TRUE)
dir.create(file.path(tmp, "work", "bots", "latest"), recursive = TRUE)
set.seed(4)
words <- c("layoffs", "data", "center", "artists", "chatgpt", "jobs", "county", "prompt", "copyright", "grid", "model")
para <- function(n) paste(sample(words, n, replace = TRUE), collapse = " ")
make <- function(prefix, n, months, ai, kind) {
  ids <- paste0(prefix, seq_len(n))
  body <- vapply(seq_len(n), function(i) paste("AI", para(25), "number", i), "")
  body[seq(3, n, 10)] <- "too short AI text"                                        # < 20 words: never drawn
  body[seq(5, n, 10)] <- paste("I am a bot, this action was performed automatically.", para(25))
  body[seq(7, n, 20)] <- "> quoted parent\nthe same reply about AI and jobs and models and grids again and again and again and again for sure"
  txt <- if (kind == "submissions") paste0("Title ", seq_len(n), " about AI\n", body) else body
  tibble(id = ids, month = rep(months, length.out = n), ai = rep(ai, length.out = n), text = txt)
}
write_parquet(make("t3_aa", 300, c("2025-07", "2025-08", "2025-09", "2025-10"), c(TRUE, FALSE), "submissions"),
              file.path(texts, "antiai_submissions.parquet"))
write_parquet(make("t1_aa", 300, c("2025-07", "2025-08", "2025-09", "2025-01"), c(TRUE, FALSE), "comments"),
              file.path(texts, "antiai_comments.parquet"))
write_json(list(scope = "whole"), file.path(texts, "antiai.json"), auto_unbox = TRUE)
write_parquet(make("t1_cc", 300, c("2025-03", "2025-06", "2024-05"), c(TRUE, TRUE, FALSE), "comments"),
              file.path(texts, "conservative_comments.parquet"))
write_parquet(make("t1_oh", 200, c("2025-02", "2023-01"), c(TRUE, FALSE), "comments"), file.path(texts, "ohio_comments.parquet"))
write_parquet(make("t3_oh", 100, c("2025-04"), c(TRUE, FALSE), "submissions"), file.path(texts, "ohio_submissions.parquet"))
write_parquet(tibble(id = c("t1_aa1", "t1_aa11")), file.path(tmp, "work", "bots", "latest", "bot_ids.parquet"))

alloc <- tibble(
  tier = c("focal", "focal", "focal", "focal", "category"),
  group = c("antiai", "antiai", "Conservative", "Conservative", "State and local"),
  subreddit = c("antiai", "antiai", "Conservative", "Conservative", "(rest of the category)"),
  category = c("AI communities", "AI communities", "Politics: partisan", "Politics: partisan", "State and local"),
  kind = c("posts", "comments", "comments", "posts", "posts and comments"),
  cell_unit = c("quarter", "quarter", "period", "period", "period"),
  cell = c("2025Q3", "2025Q3", "2025", "2024", "2025"),
  N = c(100, 100, 100, 50, 80), n_cap400 = c(100, 100, 100, 0, 80), n_cap1000 = c(300, 300, 200, 0, 200))
write_csv(alloc, file.path(tmp, "allocation.csv"))
cfg <- file.path(tmp, "paths.yaml")
writeLines(c(sprintf('work_root: "%s"', file.path(tmp, "work")),
             sprintf('outputs_root: "%s"', file.path(tmp, "outputs"))), cfg)
run <- function(...) {
  out <- system2(file.path(R.home("bin"), "Rscript"), c(file.path(repo, "scripts", "20_hand_sample.R"), "--config", cfg,
                 "--allocation", file.path(tmp, "allocation.csv"), "--n", "20", ...), stdout = TRUE, stderr = TRUE,
                 env = "LC_ALL=C.UTF-8")
  if (!is.null(attr(out, "status"))) { cat(out, sep = "\n"); stop("20_hand_sample.R failed") }
  d <- tail(sort(list.dirs(file.path(tmp, "outputs", "hand_coding"), recursive = FALSE)), 1)
  list(dir = d, s = read_csv(file.path(d, "hand_sample.csv"), show_col_types = FALSE),
       cells = read_csv(file.path(d, "cells.csv"), show_col_types = FALSE))
}
r <- run()
s <- r$s
src <- bind_rows(lapply(list.files(texts, "parquet$", full.names = TRUE), read_parquet))
s <- left_join(s, src |> select(id, ai, month_src = month, raw = text), by = "id")
check("20 texts, in proportion to the allocation (6, 6, 4, 0, 4)",
      nrow(s) == 20 && all(r$cells$wanted == c(6, 6, 4, 4)) && all(r$cells$drawn == r$cells$wanted))
check("measurement half only", all(half_of(s$id) == 1L))
check("keyword matches outside the whole AI community", all(s$ai[s$subreddit != "antiai"]))
check("whole AI community: non-matches can be drawn", any(!s$ai[s$subreddit == "antiai"]))
check("cells' months only (2025Q3 for r/antiai; 2025 elsewhere)",
      all(quarter_of(s$month_src[s$subreddit == "antiai"]) == "2025Q3") && all(substr(s$month_src[s$subreddit != "antiai"], 1, 4) == "2025"))
check("no bot texts, bot ids or short texts", !any(grepl(BOT_TEXT_RE, s$raw, perl = TRUE)) &&
        !any(s$id %in% c("t1_aa1", "t1_aa11")) && all(n_words(clean_text(s$raw)) >= 20))
check("no duplicate texts", !anyDuplicated(s$text))
check("cleaned: no quoted lines", !any(grepl("quoted parent", s$text)))
check("posts have their title apart", all(grepl("^Title", s$title[s$kind == "post"])) && all(is.na(s$title[s$kind == "comment"])))
check("coding columns present and blank", all(c("ai_relevant", "topic_1", "valence_1", "emotion_target_2", "arousal", "reasoning") %in% names(s)) &&
        all(is.na(s$emotion)))
xl <- file.path(r$dir, "hand_coding.xlsx")
tmpx <- file.path(tmp, "x"); unzip(xl, exdir = tmpx)
sheet_xml <- paste(readLines(file.path(tmpx, "xl", "worksheets", "sheet1.xml"), warn = FALSE), collapse = "")
# lists on another sheet are stored in Excel's extension format (x14), which rejects values not in the list
check("16 dropdown columns in the coding sheet", lengths(regmatches(sheet_xml, gregexpr("<x14:dataValidation type=\"list\"", sheet_xml))) == 16 &&
        grepl("showErrorMessage=\"1\"", sheet_xml))
lists_sheet <- openxlsx::read.xlsx(xl, sheet = "lists")
check("valence and arousal dropdowns: their own five labels",
      identical(na.omit(lists_sheet$valence)[1:5], c("very negative", "negative", "neutral", "positive", "very positive")) &&
        identical(na.omit(lists_sheet$arousal)[1:5], c("very low", "low", "moderate", "high", "very high")) &&
        grepl("'lists'!\\$E\\$2:\\$E\\$6", sheet_xml) && grepl("'lists'!\\$F\\$2:\\$F\\$6", sheet_xml))
cb <- openxlsx::read.xlsx(xl, sheet = "codebook")
check("codebook sheet (v2 by default): 25 topics, 14 targets, 11 emotions", sum(cb$field == "topic") == 25 &&
        sum(cb$field == "target") == 14 && sum(cb$field == "emotion") == 11 && "businesses_non_ai" %in% cb$code)
check("written to outputs/, nothing under work_root", file.exists(file.path(tmp, "outputs", "hand_coding", basename(r$dir), "hand_coding.xlsx")) &&
        !dir.exists(file.path(tmp, "work", "hand_coding")))

Sys.sleep(1.1)
r2 <- run("--exclude-ids", file.path(r$dir, "hand_sample.csv"), "--seed", "7")
check("--exclude-ids: a second round shares no text with the first", !any(r2$s$id %in% s$id) && nrow(r2$s) == 20)

# 3. A category whose only subreddit is focal (General: r/AskReddit). "(all in the category)" in the allocation
#    draws from it; "(rest of the category)" has nothing left, so that run falls short and --top-up fills the gap.
write_parquet(make("t1_ar", 300, c("2025-05", "2025-06"), c(TRUE, TRUE, FALSE), "comments"), file.path(texts, "askreddit_comments.parquet"))
gen <- tibble(tier = c("focal", "category"), group = c("AskReddit", "General (comparator)"),
              subreddit = c("AskReddit", "(rest of the category)"), category = "General (comparator)",
              kind = c("comments", "posts and comments"), cell_unit = "period", cell = "2025", N = 100,
              n_cap400 = 100, n_cap1000 = c(500, 500))
write_csv(gen, file.path(tmp, "alloc_rest.csv"))
write_csv(mutate(gen, subreddit = c("AskReddit", "(all in the category)")), file.path(tmp, "alloc_all.csv"))
run_alloc <- function(alloc, ...) {
  out <- system2(file.path(R.home("bin"), "Rscript"), c(file.path(repo, "scripts", "20_hand_sample.R"), "--config", cfg,
                 "--allocation", file.path(tmp, alloc), ...), stdout = TRUE, stderr = TRUE, env = "LC_ALL=C.UTF-8")
  if (!is.null(attr(out, "status"))) { cat(out, sep = "\n"); stop("20_hand_sample.R failed") }
  d <- tail(sort(list.dirs(file.path(tmp, "outputs", "hand_coding"), recursive = FALSE)), 1)
  list(dir = d, s = read_csv(file.path(d, "hand_sample.csv"), show_col_types = FALSE),
       cells = read_csv(file.path(d, "cells.csv"), show_col_types = FALSE))
}
Sys.sleep(1.1); ra <- run_alloc("alloc_all.csv", "--n", "10")
check("'(all in the category)': a category whose only subreddit is focal still gets its texts",
      nrow(ra$s) == 10 && all(ra$cells$drawn == ra$cells$wanted) && sum(ra$s$subreddit == "AskReddit") == 10)
Sys.sleep(1.1); rr <- run_alloc("alloc_rest.csv", "--n", "10")
check("'(rest of the category)': nothing left outside the focal tier, so the run falls short (5 of 10)",
      nrow(rr$s) == 5 && rr$cells$drawn[rr$cells$tier == "category"] == 0)
Sys.sleep(1.1); rt <- run_alloc("alloc_all.csv", "--top-up", rr$dir)
check("--top-up: draws only the shortfall (5), in the short cell, none of the earlier texts",
      nrow(rt$s) == 5 && all(rt$cells$tier == "category") && !any(rt$s$id %in% rr$s$id))
check("--top-up: rows numbered after the earlier run's", min(rt$s$row) == max(rr$s$row) + 1)

# --blank-from: a blank sheet for the texts of an existing sample (a second coder), nothing drawn, the original untouched
orig_md5 <- tools::md5sum(file.path(r$dir, "hand_coding.xlsx"))
Sys.sleep(1.1)
outb <- system2(file.path(R.home("bin"), "Rscript"), c(file.path(repo, "scripts", "20_hand_sample.R"), "--config", cfg,
                "--blank-from", r$dir, "--codebook", "v1"), stdout = TRUE, stderr = TRUE, env = "LC_ALL=C.UTF-8")
bd <- file.path(tmp, "outputs", "hand_coding")
bdir <- tail(sort(list.files(bd, paste0(basename(r$dir), "_blank_v1$"), full.names = TRUE)), 1)
bs <- if (length(bdir)) openxlsx::read.xlsx(file.path(bdir, "hand_coding.xlsx"), sheet = "coding") else NULL
bcb <- if (length(bdir)) openxlsx::read.xlsx(file.path(bdir, "hand_coding.xlsx"), sheet = "codebook") else NULL
check("--blank-from: same texts and rows, coding columns blank, the chosen codebook (v1: 26 topics), original untouched",
      is.null(attr(outb, "status")) && !is.null(bs) && identical(bs$id, s$id) && identical(as.integer(bs$row), as.integer(s$row)) &&
        all(is.na(bs$emotion)) && sum(bcb$field == "topic") == 26 && !file.exists(file.path(bdir, "cells.csv")) &&
        identical(tools::md5sum(file.path(r$dir, "hand_coding.xlsx")), orig_md5))

cat(if (fails) sprintf("%d test(s) failed\n", fails) else "All tests passed.\n")
quit(status = if (fails) 1 else 0)
