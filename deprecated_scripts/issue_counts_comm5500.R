# 01_issue_counts.R: keyword topics in the AI talk.
##
#   Rscript scripts/01_issue_counts.R                                  # every subreddit, whole AI communities
#   Rscript scripts/01_issue_counts.R --subreddits antiai Conservative # small test first
#   Rscript scripts/01_issue_counts.R --scope keywords                 # keyword matches only (as the Python version)
#

#
# Which texts (--scope):
#   whole (default)  in an AI community extracted whole by 05_ai_texts.py --whole-communities, every post and
#                    comment: the community is about AI by its own definition. Elsewhere, the keyword matches.
#   keywords         keyword matches everywhere (the AI filter's `ai` flag), as 06_issue_counts.py did.
#   The scope used for each subreddit is a column in every output.
#
# Packages: install.packages(c("arrow", "dplyr", "tidyr", "readr", "yaml", "jsonlite"))

suppressPackageStartupMessages({
  library(arrow); library(dplyr); library(tidyr); library(readr); library(yaml); library(jsonlite)
})

TOTAL <- "(all texts)"
NONE <- "(no category)"
SNIPPET <- 600                     # characters of text shown per sample row
WHOLE_CATEGORY <- "AI communities"

# --------------------------------------------------------------------------- options and paths

args <- commandArgs(trailingOnly = TRUE)
opt <- function(name, default = NULL, multi = FALSE) {
  i <- which(args == paste0("--", name))
  if (!length(i)) return(default)
  if (!multi) return(args[i + 1])
  rest <- args[-seq_len(i)]
  stop_at <- which(startsWith(rest, "--"))
  if (length(stop_at)) rest[seq_len(stop_at[1] - 1)] else rest
}

# Find the repo folder whether run with Rscript, sourced in R / RStudio / VS Code, or run line by line
find_repo <- function() {
  f <- sub("--file=", "", grep("--file=", commandArgs(FALSE), value = TRUE))           # Rscript
  if (!length(f)) f <- tryCatch(sys.frame(1)$ofile, error = function(e) NULL)           # source()
  if (length(f) && nzchar(f[1])) return(normalizePath(file.path(dirname(f[1]), "..")))
  wd <- getwd()                                                                          # line by line
  if (file.exists(file.path(wd, "scripts", "01_issue_counts.R"))) return(normalizePath(wd))
  if (basename(wd) == "scripts") return(normalizePath(file.path(wd, "..")))
  stop("Run from the repo folder (setwd() to the COMM 5500 repo) or source the script by its path.")
}
repo <- find_repo()

cfg_path <- opt("config", file.path(repo, "config", "paths.yaml"))
if (!file.exists(cfg_path)) stop(cfg_path, " not found: copy config/paths.example.yaml to config/paths.yaml and edit it")
cfg <- read_yaml(cfg_path)
for (k in c("source_root", "work_root")) if (is.null(cfg[[k]])) stop("Set ", k, " in ", cfg_path)
outputs_root <- if (!is.null(cfg$outputs_root)) cfg$outputs_root else file.path(repo, "outputs")

issues_path <- opt("issues", file.path(repo, "config", "issues.csv"))
scope_arg <- opt("scope", "whole")
if (!scope_arg %in% c("whole", "keywords")) stop("--scope must be whole or keywords")
n_sample <- as.integer(opt("sample", "15"))
seed <- as.integer(opt("seed", "20261118"))
only_subs <- tolower(opt("subreddits", NULL, multi = TRUE))

texts_dir <- file.path(cfg$source_root, "ai_texts")
if (!dir.exists(texts_dir)) stop("Not found: ", texts_dir, " (run 05_ai_texts.py, or check source_root)")
started <- Sys.time()

# --------------------------------------------------------------------------- the lists

# Each category becomes one pattern: its included terms joined with |, each wrapped in (?i:...) unless the term is
# case-sensitive. A text mentions the category if the pattern is found anywhere in it.
issue_rows <- read_csv(issues_path, col_types = cols(.default = "c"), na = character()) |>
  filter(tolower(include) == "yes", pattern != "") |>
  mutate(pattern = if_else(startsWith(tolower(case_sensitive), "yes"), pattern, paste0("(?i:", pattern, ")")))
issues <- issue_rows |>
  group_by(issue) |>
  summarise(pattern = paste0("(?:", pattern, ")", collapse = "|"), .groups = "drop")
issues <- issues[match(unique(issue_rows$issue), issues$issue), ]      # keep the file's order
cat(nrow(issues), "categories from", issues_path, "\n")

subs <- read_csv(file.path(repo, "config", "subreddits.csv"), col_types = cols(.default = "c"), na = character()) |>
  filter(tolower(include) == "yes") |>
  mutate(key = tolower(sub("^/?r/", "", trimws(subreddit))))
if (length(only_subs)) subs <- filter(subs, key %in% sub("^/?r/", "", only_subs))

bot_path <- file.path(cfg$source_root, "bots", "latest", "bot_ids.parquet")
bot_ids <- if (file.exists(bot_path)) read_parquet(bot_path, col_select = "id")$id else character()
cat(if (length(bot_ids)) sprintf("Leaving out %s bot or template texts (01b_bot_texts.py)\n", format(length(bot_ids), big.mark = ","))
    else "No bot list found (run 01b_bot_texts.py to leave bot texts out)\n")

# Whole AI community (05 --whole-communities) or keyword matches only, for one subreddit
scope_of <- function(key, category) {
  if (scope_arg != "whole" || category != WHOLE_CATEGORY) return("keywords")
  info_path <- file.path(texts_dir, paste0(key, ".json"))
  info <- if (file.exists(info_path)) tryCatch(fromJSON(info_path), error = function(e) list()) else list()
  if (identical(info$scope, "whole")) "whole" else "keywords"
}

# The text around the first match, so the hand-checker sees why the row was picked
snippet <- function(text, pattern) {
  if (is.na(text) || nchar(text) <= SNIPPET) return(text)
  pos <- tryCatch(regexpr(pattern, text, perl = TRUE)[1], error = function(e) -1L)
  if (pos < 1) return(substr(text, 1, SNIPPET))
  start <- max(1, min(pos - SNIPPET %/% 2, nchar(text) - SNIPPET + 1))
  paste0(if (start > 1) "..." else "", substr(text, start, start + SNIPPET - 1),
         if (start + SNIPPET - 1 < nchar(text)) "..." else "")
}

# --------------------------------------------------------------------------- run folder

root <- file.path(cfg$work_root, "issue_counts")
run_id <- format(started, "%Y%m%d_%H%M%S")
run_dir <- file.path(root, "runs", run_id)
n <- 2
while (dir.exists(run_dir)) { run_dir <- file.path(root, "runs", paste0(run_id, "_", n)); n <- n + 1 }
dir.create(file.path(run_dir, "item_flags"), recursive = TRUE)

# --------------------------------------------------------------------------- count, subreddit by subreddit

set.seed(seed)
counts <- list()
pool <- list()
texts_read <- 0
for (i in seq_len(nrow(subs))) {
  key <- subs$key[i]; category <- subs$category[i]
  scope <- scope_of(key, category)
  for (kind in c("submissions", "comments")) {
    f <- file.path(texts_dir, paste0(key, "_", kind, ".parquet"))
    if (!file.exists(f)) next

    # The texts in scope, read into Arrow (not yet into R)
    tbl <- read_parquet(f, col_select = c("id", "month", "ai", "text"), as_data_frame = FALSE)
    if (scope == "keywords") tbl <- tbl |> filter(ai)
    if (length(bot_ids)) tbl <- tbl |> filter(!id %in% bot_ids)
    tbl <- compute(tbl)
    if (tbl$num_rows == 0) next
    texts_read <- texts_read + tbl$num_rows

    # One TRUE/FALSE column per category, computed and kept inside Arrow (1 bit per flag, so even a whole AI
    # community fits in memory). str_detect() there uses the same regex engine (RE2) as the Python scripts, so
    # each pattern matches exactly as it was tested. `detect` is the list of expressions, one per category:
    # e.g. labor_automation = str_detect(text, "<its pattern>").
    hit_cols <- issues$issue
    detect <- setNames(lapply(issues$pattern, function(p) rlang::expr(str_detect(text, !!p))), hit_cols)
    any_hit <- Reduce(function(a, b) rlang::expr(!!a | !!b), rlang::syms(hit_cols))
    flags <- tbl |>
      transmute(id, month, !!!detect) |>
      mutate(!!NONE := !(!!any_hit)) |>
      compute()
    write_parquet(flags |> select(id, month, all_of(hit_cols)),
                  file.path(run_dir, "item_flags", paste0(key, "_", kind, ".parquet")))

    # Counts per month: the total, each category and "(no category)" (summed in Arrow; only the counts come to R)
    counts[[length(counts) + 1]] <- flags |>
      group_by(month) |>
      summarise(!!TOTAL := n(), across(all_of(c(hit_cols, NONE)), ~ sum(as.integer(.x)))) |>
      collect() |>
      pivot_longer(-month, names_to = "issue", values_to = "n") |>
      filter(n > 0) |>
      mutate(subreddit = subs$subreddit[i], category = category, scope = scope,
             col = if (kind == "submissions") "posts" else "comments")

    # Hand-check candidates: up to n_sample texts per category from this file
    ids <- flags |> pull(id, as_vector = TRUE)
    months <- flags |> pull(month, as_vector = TRUE)
    for (j in seq_len(nrow(issues))) {
      idx <- which(flags |> pull(!!issues$issue[j], as_vector = TRUE))
      if (!length(idx)) next
      take <- if (length(idx) > n_sample) sample(idx, n_sample) else idx
      picked <- tbl |> filter(id %in% ids[take]) |> select(id, text) |> collect()
      pool[[length(pool) + 1]] <- tibble(
        subreddit = subs$subreddit[i], category = category, scope = scope, kind = kind, id = picked$id,
        issue = issues$issue[j], month = months[match(picked$id, ids)],
        text = vapply(picked$text, snippet, character(1), pattern = issues$pattern[j], USE.NAMES = FALSE))
    }
  }
  cat(sprintf("r/%s (%s)  ", subs$subreddit[i], scope))
}
cat("\n")
if (!length(counts)) stop("No texts found in ", texts_dir, " for the subreddits listed")

# --------------------------------------------------------------------------- tables

monthly <- bind_rows(counts) |>
  group_by(subreddit, category, scope, month, issue, col) |>
  summarise(n = sum(n), .groups = "drop") |>
  pivot_wider(names_from = col, values_from = n, values_fill = 0)
for (c in c("posts", "comments")) if (!c %in% names(monthly)) monthly[[c]] <- 0L
monthly <- monthly |>
  select(subreddit, category, scope, month, issue, posts, comments) |>
  arrange(category, subreddit, month, issue)

# The final sample: n_sample per category, drawn from the candidates of every subreddit
sample_rows <- bind_rows(pool) |>
  group_by(issue) |>
  slice_sample(n = n_sample) |>
  ungroup() |>
  arrange(issue, category, subreddit) |>
  mutate(relevant = "", notes = "")

# --------------------------------------------------------------------------- write

write_csv(monthly, file.path(run_dir, "issue_monthly.csv"))
write_excel_csv(sample_rows, file.path(run_dir, "issue_sample.csv"))      # UTF-8 with BOM, so Excel reads accents
file.copy(issues_path, file.path(run_dir, "issues.csv"))
write_json(list(
  run_id = basename(run_dir), started = format(started, "%Y-%m-%dT%H:%M:%S"),
  finished = format(Sys.time(), "%Y-%m-%dT%H:%M:%S"), command = c("01_issue_counts.R", args),
  scope = scope_arg, texts_folder = texts_dir, issues_file = issues_path, categories = issues$issue,
  texts_read = texts_read, rows = nrow(monthly), sample_rows = nrow(sample_rows), bot_texts_skipped = length(bot_ids),
  scope_by_subreddit = as.list(setNames(unique(monthly[c("subreddit", "scope")])$scope,
                                        unique(monthly[c("subreddit", "scope")])$subreddit))),
  file.path(run_dir, "run_info.json"), auto_unbox = TRUE, pretty = TRUE)

# Copies of the tables (not the flag files) to latest/ and to the repo's outputs/ folder
tables <- c("issue_monthly.csv", "issue_sample.csv", "issues.csv", "run_info.json")
shared <- file.path(outputs_root, "issue_counts")
for (dest in c(file.path(root, "latest"), file.path(shared, "runs", basename(run_dir)), file.path(shared, "latest"))) {
  dir.create(dest, recursive = TRUE, showWarnings = FALSE)
  ok <- suppressWarnings(file.copy(file.path(run_dir, tables), dest, overwrite = TRUE))
  if (!all(ok)) cat("  Not updated (open in Excel?):", file.path(dest, tables[!ok]), "\n")
}
cat(sprintf("%s texts; %s rows, %s sample rows -> %s\n", format(texts_read, big.mark = ","),
            format(nrow(monthly), big.mark = ","), nrow(sample_rows), run_dir))
