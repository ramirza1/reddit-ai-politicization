# helpers.R: shared functions for the R scripts that draw texts (20_hand_sample.R and the LLM sample script).
# Provenance: COMM_5500_Project-Analysis scripts/helpers.R (commit cfa247e), brought here on 11 Dec 2026. Unchanged apart from
# paths (one working folder, work_root, in place of source_root), script numbers and file names.
#
# The text rules are ports of 09_topics.py, so every script draws and shows texts the same way:
#   clean_text()   09's clean(): quoted lines, markdown links, URLs, invisible spacers, HTML entities, u/ mentions,
#                  markup and repeated whitespace removed (cleaning version c2)
#   half_of()      09's half(): 0 = discovery half (topic models), 1 = measurement half (LLM coding), fixed by an
#                  md5 hash of the id, so the two halves can never overlap
#   period_of()    09's periods by year (the allocation's cells)
# tests/test_hand_sample.R checks clean_text() and half_of() against the Python originals.

suppressPackageStartupMessages({ library(yaml); library(readr); library(dplyr); library(jsonlite) })

PERIODS <- tibble::tribble(                      # 09_topics.py --periods years (the allocation's periods)
  ~period,           ~first,    ~last,
  "before ChatGPT",  "2021-11", "2022-11",
  "Dec 2022-2023",   "2022-12", "2023-12",
  "2024",            "2024-01", "2024-12",
  "2025",            "2025-01", "2025-12",
  "2026 (Jan-Oct)",  "2026-01", "2026-10")
WHOLE_CATEGORY <- "AI communities"
MIN_WORDS <- 20                                  # as 09_topics.py and the allocation
BOT_TEXT_RE <- paste0("(?i)\\bI am a bot\\b|this action was performed automatically|beep boop|",
                      "contact the moderators of this subreddit|\\bthis is an automated\\b")

# Find the repo folder whether run with Rscript, sourced, or run line by line
find_repo <- function(marker) {
  f <- sub("--file=", "", grep("--file=", commandArgs(FALSE), value = TRUE))
  if (!length(f)) f <- tryCatch(sys.frame(1)$ofile, error = function(e) NULL)
  if (length(f) && nzchar(f[1])) return(normalizePath(file.path(dirname(f[1]), "..")))
  wd <- getwd()
  if (file.exists(file.path(wd, "scripts", marker))) return(normalizePath(wd))
  if (basename(wd) == "scripts") return(normalizePath(file.path(wd, "..")))
  stop("Run from the repo folder (setwd() to the reddit-ai-politicization repo) or source the script by its path.")
}

read_paths <- function(cfg_path) {
  if (!file.exists(cfg_path)) stop(cfg_path, " not found: copy config/paths.example.yaml to config/paths.yaml")
  cfg <- read_yaml(cfg_path)
  for (k in c("work_root")) if (is.null(cfg[[k]])) stop("Set ", k, " in ", cfg_path)
  cfg
}

norm_sub <- function(x) tolower(sub("^/?r/", "", trimws(x)))

# --------------------------------------------------------------------------- text (09_topics.py, clean version c2)

html_unescape <- function(x) {
  # the HTML entities Reddit text contains: numeric (&#39; &#x27;) and the common named ones; &amp; last
  # as Python's html.unescape: invalid code points (0, surrogates, beyond Unicode) become the replacement character
  char_of <- function(v) {
    ok <- !is.na(v) & v > 0 & v < 1114112 & (v < 55296 | v > 57343)
    vapply(ifelse(ok, v, 65533), function(i) intToUtf8(as.integer(i)), "")
  }
  dec <- function(m) char_of(suppressWarnings(as.numeric(sub("^&#0*([0-9]+);$", "\\1", m))))
  hex <- function(m) char_of(suppressWarnings(as.numeric(strtoi(sub("^&#[xX]0*([0-9a-fA-F]+);$", "\\1", m), 16L))))
  sub_all <- function(x, pattern, f) {
    hit <- grepl(pattern, x, perl = TRUE)
    x[hit] <- vapply(x[hit], function(s) {
      m <- gregexpr(pattern, s, perl = TRUE)
      regmatches(s, m) <- list(f(regmatches(s, m)[[1]]))
      s
    }, "", USE.NAMES = FALSE)
    x
  }
  x <- sub_all(x, "&#0*[0-9]+;", dec)
  x <- sub_all(x, "&#[xX]0*[0-9a-fA-F]+;", hex)
  for (e in list(c("&lt;", "<"), c("&gt;", ">"), c("&quot;", "\""), c("&apos;", "'"), c("&amp;", "&")))
    x <- gsub(e[1], e[2], x, fixed = TRUE)
  x
}

clean_text <- function(x) {
  x[is.na(x)] <- ""
  x <- gsub("(*UCP)(?m)^\\s*(?:>|&gt;).*$", " ", x, perl = TRUE)            # quoted lines (they repeat the parent)
  x <- gsub("\\[([^\\]]*)\\]\\([^)]*\\)", "\\1", x, perl = TRUE)            # [link text](url) -> link text
  x <- gsub("(*UCP)https?://\\S+|www\\.\\S+", " ", x, perl = TRUE)          # URLs
  x <- gsub("&#x200[bB];|&nbsp;", " ", x, perl = TRUE)                     # invisible spacers ...
  x <- gsub(intToUtf8(0x200B), " ", x, fixed = TRUE)                       # ... and the zero-width space itself
  x <- html_unescape(x)
  x <- gsub("(*UCP)(?<![\\w/])/?u/[A-Za-z0-9_-]+", " ", x, perl = TRUE)     # u/name mentions
  x <- gsub("[*_~`#|^]+|\\\\", " ", x, perl = TRUE)                         # markdown markup
  trimws(gsub("(*UCP)\\s+", " ", x, perl = TRUE))
}

n_words <- function(x) ifelse(nzchar(x), lengths(strsplit(x, " ", fixed = TRUE)), 0L)

# 0 = discovery half, 1 = measurement half (09's half(): md5 of the id, first 8 hex digits, mod 2; the parity of
# an 8-digit hex number is the parity of its last digit)
half_of <- function(ids) as.integer(strtoi(substr(as.character(openssl::md5(as.character(ids))), 8, 8), 16L) %% 2L)

period_of <- function(month) {
  out <- rep(NA_character_, length(month))
  for (i in seq_len(nrow(PERIODS))) out[month >= PERIODS$first[i] & month <= PERIODS$last[i]] <- PERIODS$period[i]
  out
}
quarter_of <- function(month) paste0(substr(month, 1, 4), "Q", (as.integer(substr(month, 6, 7)) - 1) %/% 3 + 1)

# A post's text in the working set is title + "\n" + body (05_ai_texts.py): split it back for display and coding
split_post <- function(text) {
  text[is.na(text)] <- ""
  nl <- regexpr("\n", text, fixed = TRUE)
  list(title = ifelse(nl > 0, substr(text, 1, nl - 1), text),
       body = ifelse(nl > 0, substr(text, nl + 1, nchar(text)), ""))
}

# Whole AI community (05 --whole-communities) or keyword matches only (common.text_scope with --scope whole)
scope_of <- function(texts_dir, sub, category) {
  if (category != WHOLE_CATEGORY) return("keywords")
  p <- file.path(texts_dir, paste0(norm_sub(sub), ".json"))
  info <- if (file.exists(p)) tryCatch(fromJSON(p), error = function(e) list()) else list()
  if (identical(info$scope, "whole")) "whole" else "keywords"
}

read_bot_ids <- function(work_root) {
  p <- file.path(work_root, "bots", "latest", "bot_ids.parquet")
  if (file.exists(p)) arrow::read_parquet(p, col_select = "id")$id else character()
}
