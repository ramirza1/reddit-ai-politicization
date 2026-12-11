# 20_hand_sample.R: draw the hand-coding sample by the allocation, and write it as a coding sheet.
# Provenance: COMM_5500_Project-Analysis scripts/04_hand_sample.R (commit cfa247e), brought here on 11 Dec 2026. Unchanged apart from
# paths (one working folder, work_root, in place of source_root), script numbers and file names.
#
#   Rscript scripts/20_hand_sample.R                    # 150 texts, in proportion to the cap-1,000 allocation
#   Rscript scripts/20_hand_sample.R --n 100 --cap 400  # another size, or the cap-400 allocation
#   or in R / RStudio / VS Code: source("scripts/20_hand_sample.R") with the repo folder as working directory
#
# Options: --config <paths.yaml>, --n <texts> (default 150), --cap 400|1000 (default 1000), --seed (default 20261205),
#          --allocation <csv> (default config/allocation_full_run_20261206.csv),
#          --exclude-ids <csv with an id column> (texts already coded, e.g. an earlier round), --label <name>,
#          --codebook <v1|v2> (default v2: the dropdowns, codebook sheet and instructions of that version),
#          --blank-from <run folder or hand_sample.csv> (no draw: a blank coding sheet for the texts of an existing
#          sample, e.g. for a second coder; written to a new folder <run>_blank_<codebook>, the coded file untouched),
#          --top-up <earlier run folder> (draw only the texts that run fell short of, in the cells it fell short in;
#          rows numbered after its last row, so the new sheet's rows can be pasted under the old ones)
#
# What it draws: a random subsample of the texts the LLM will code, so the hand codes stand for the same population.
#   1. Cells: config/allocation_full_run_20261206.csv (17_sample_allocation.py), two tiers: the 17 focal subreddits by period or quarter,
#      posts and comments apart; and the rest of each community category by period. The n texts are spread over
#      the cells in proportion to the items the allocation gives each cell (n_cap1000 or n_cap400), by systematic
#      sampling in the file's order (tier, group, kind, cell), so every group gets its share and most cells get 0 or
#      1 text. Small subreddits may get none: their allocation is small.
#   2. Texts in a cell, by the allocation's rules: the subreddit's scope (every post and comment of a whole AI
#      community, keyword matches elsewhere; the category tier always keyword matches), the cell's months, series
#      start, bot and template texts left out. Then the topic model's rules: the MEASUREMENT half only (half_of() = 1;
#      the topic models read only the discovery half, so no text here was used to find the topics), cleaned
#      (clean_text(), as 09_topics.py), at least 20 words after cleaning, no exact duplicates. Drawn at random
#      (fixed seed).
#
# Reads: config/allocation_full_run_20261206.csv, config/subreddits.csv, config/codebook_<v>.csv (the dropdown lists);
#        <work_root>/ai_texts/ (05_ai_texts.py) and <work_root>/bots/latest/bot_ids.parquet (01b_bot_texts.py).
# Writes <outputs_root>/hand_coding/<YYYYMMDD_HHMMSS>_<label>/ (outputs/ in the project folder by default; Git ignores it):
#   hand_coding.xlsx   sheet "coding": one row per text (subreddit, kind, period, title, text) and the coding
#                      columns with dropdowns; "instructions"; "codebook" (every code with its description); a
#                      hidden "lists" sheet that feeds the dropdowns
#   hand_sample.csv    the same rows without dropdowns (CSV cannot hold them), for scripts
#   cells.csv          the cells drawn from, with texts wanted and found; sample_info.json: settings and counts
#
# Coding columns (docs/llm/LLM_Prompt_<v>.md; the model's JSON fields in brackets):
#   ai_relevant (ai_relevant.value): true / false
#   topic_1-3 (topics.labels): topic codes; proposed_new_topic: only if no topic fits
#   target_1-3 with valence_1-3 (targets[].target, .valence): valence toward that target, very negative ... very positive
#   other_name (targets[].other_name): the name for a target coded "other"
#   emotion (emotion.label), emotion_target_1-2 (emotion.targets): the dominant emotion and who it is aimed at
#   arousal (arousal.value): very low, low, moderate, high, very high
#   seeks_information, anti_ai_insult (flags): true / false
#   reasoning: optional, one column
# The model's numeric valence (-1 to 1) and arousal (0 to 100) are compared in five bands (config/codebook_<v>.csv).
#
# Packages: install.packages(c("arrow", "dplyr", "readr", "yaml", "jsonlite", "openssl", "openxlsx"))

suppressPackageStartupMessages({ library(arrow); library(dplyr); library(readr); library(jsonlite); library(openxlsx) })

args <- commandArgs(trailingOnly = TRUE)
opt <- function(name, default = NULL) { i <- which(args == paste0("--", name)); if (length(i)) args[i + 1] else default }

source_helpers <- function() {
  f <- sub("--file=", "", grep("--file=", commandArgs(FALSE), value = TRUE))
  here <- if (length(f)) dirname(f[1]) else if (file.exists("scripts/helpers.R")) "scripts" else "."
  source(file.path(here, "helpers.R")); source(file.path(here, "sampling.R"))
}
source_helpers()
repo <- find_repo("20_hand_sample.R")
cfg <- read_paths(opt("config", file.path(repo, "config", "paths.yaml")))
outputs_root <- if (!is.null(cfg$outputs_root)) cfg$outputs_root else file.path(repo, "outputs")

n_total <- as.integer(opt("n", "150"))
cap <- opt("cap", "1000")
seed <- as.integer(opt("seed", "20261205"))
label <- opt("label", paste0("n", n_total, "_cap", cap))
exclude_path <- opt("exclude-ids", NULL)
codebook_version <- opt("codebook", "v2")
blank_from <- opt("blank-from", NULL)
started <- Sys.time()
if (is.null(blank_from)) {                                       # draw a new sample (sections 1-4)
texts_dir <- file.path(cfg$work_root, "ai_texts")
if (!dir.exists(texts_dir)) stop("Not found: ", texts_dir, " (run 05_ai_texts.py, or check work_root)")

# --------------------------------------------------------------------------- 1. texts per cell

alloc <- read_csv(opt("allocation", file.path(repo, "config", "allocation_full_run_20261206.csv")), show_col_types = FALSE)
ncol_ <- paste0("n_cap", cap)
if (!ncol_ %in% names(alloc)) stop("No column ", ncol_, " in allocation.csv (caps there: ",
                                   paste(sub("n_cap", "", grep("^n_cap", names(alloc), value = TRUE)), collapse = ", "), ")")
alloc <- alloc |> mutate(order = row_number(), alloc_n = .data[[ncol_]])

# Systematic sampling: lay the cells end to end, each as long as its share of n, and take n equally spaced points
# from a random start; a cell gets as many texts as points fall in it (its expected share, rounded up or down).
set.seed(seed)
u <- runif(1)
cum <- cumsum(n_total * alloc$alloc_n / sum(alloc$alloc_n))
alloc$wanted <- as.integer(floor(cum - u) - floor(c(0, head(cum, -1)) - u))
stopifnot(sum(alloc$wanted) == n_total)

# --top-up <earlier run folder>: draw only what that run fell short by, cell by cell, and none of its texts
top_up <- opt("top-up", NULL)
row_start <- 0
if (!is.null(top_up)) {
  prev <- read_csv(file.path(top_up, "cells.csv"), show_col_types = FALSE)
  short <- prev |> mutate(wanted = wanted - drawn) |> filter(wanted > 0) |>
    select(tier, group, kind, cell_unit, cell, wanted)
  if (!nrow(short)) stop("Nothing to top up: every cell in ", top_up, " got the texts it wanted")
  alloc <- alloc |> select(-wanted) |> inner_join(short, by = c("tier", "group", "kind", "cell_unit", "cell"))
  prev_sample <- read_csv(file.path(top_up, "hand_sample.csv"), show_col_types = FALSE)
  exclude_ids_topup <- prev_sample$id
  row_start <- max(prev_sample$row)
  n_total <- sum(alloc$wanted)
  label <- paste0(basename(top_up), "_topup")
  set.seed(seed + 1)                                             # a fresh random order for the top-up draws
}
cells <- filter(alloc, wanted > 0)
cat(sprintf("%d texts over %d of %d cells (cap %s allocation)\n", n_total, nrow(cells), nrow(alloc), cap))

# --------------------------------------------------------------------------- 2-4. draw (scripts/sampling.R)

subs <- read_csv(file.path(repo, "config", "subreddits.csv"), col_types = cols(.default = "c"), na = character()) |>
  filter(tolower(include) == "yes") |>
  mutate(key = norm_sub(subreddit))
bot_ids <- read_bot_ids(cfg$work_root)
skip_ids <- if (!is.null(exclude_path)) read_csv(exclude_path, show_col_types = FALSE)$id else character()
if (!is.null(top_up)) skip_ids <- union(skip_ids, exclude_ids_topup)

d <- draw_cells(cells, make_sampler(texts_dir, subs, alloc, bot_ids, skip_ids))
report <- d$report
if (!nrow(d$drawn)) stop("No texts drawn: check work_root and the allocation")
sample <- shape_sample(d$drawn, subs, row_start)
} else {                                                         # --blank-from: the texts of an existing sample
  src <- if (dir.exists(blank_from)) file.path(blank_from, "hand_sample.csv") else blank_from
  if (!file.exists(src)) stop("Not found: ", src)
  sample <- if (grepl("\\.xlsx$", src, ignore.case = TRUE)) read.xlsx(src, sheet = "coding") else
    read_csv(src, col_types = cols(.default = "c"), na = c("", "NA"))
  miss <- setdiff(c("row", "id", "subreddit", "category", "kind", "period", "title", "text"), names(sample))
  if (length(miss)) stop(src, " lacks column(s): ", paste(miss, collapse = ", "))
  sample$row <- as.integer(sample$row)
  report <- NULL; cells <- NULL; n_total <- nrow(sample)
  label <- paste0(basename(if (dir.exists(blank_from)) normalizePath(blank_from) else dirname(normalizePath(src))),
                  "_blank_", codebook_version)
  cat(sprintf("Blank coding sheet (codebook %s) for the %d texts of %s; nothing drawn\n", codebook_version, n_total, src))
}

# --------------------------------------------------------------------------- 5. the coding sheet

codebook_file <- file.path("config", sprintf("codebook_%s.csv", codebook_version))
if (!file.exists(file.path(repo, codebook_file))) stop("Not found: ", codebook_file)
codebook <- read_csv(file.path(repo, codebook_file), show_col_types = FALSE)
codes <- function(f) codebook$code[codebook$field == f]
coding_cols <- c("ai_relevant", "topic_1", "topic_2", "topic_3", "proposed_new_topic",
                 "target_1", "valence_1", "target_2", "valence_2", "target_3", "valence_3", "other_name",
                 "emotion", "emotion_target_1", "emotion_target_2", "arousal",
                 "seeks_information", "anti_ai_insult", "reasoning")
info_cols <- c("row", "id", "subreddit", "category", "kind", "period", "title", "text")
sheet <- sample[info_cols]
for (c_ in coding_cols) sheet[[c_]] <- NA_character_

lists <- list(true_false = c("true", "false"), topic = codes("topic"), target = codes("target"),
              emotion = codes("emotion"), valence = codes("valence"), arousal = codes("arousal"))
list_col <- c(ai_relevant = "true_false", topic_1 = "topic", topic_2 = "topic", topic_3 = "topic",
              target_1 = "target", target_2 = "target", target_3 = "target",
              valence_1 = "valence", valence_2 = "valence", valence_3 = "valence", emotion = "emotion",
              emotion_target_1 = "target", emotion_target_2 = "target", arousal = "arousal",
              seeks_information = "true_false", anti_ai_insult = "true_false")

instructions <- tibble(`How to code` = c(
  sprintf("One row per post or comment. Code what the text expresses as a typical reader would perceive it (codebook %s, docs/llm/LLM_Prompt_%s.md).", codebook_version, codebook_version),
  "For a post, the title and the text are one text. Comments have no title.",
  "Sarcasm and irony: code what the writer means. A quote shared without comment: the poster shares its views.",
  "ai_relevant: false if the text is not about AI; then leave the other columns blank.",
  "topic_1-3: every topic central to the text (one is usual). proposed_new_topic: 2-5 words, only if no topic fits.",
  "target_1-3: each entity the text evaluates (not entities merely mentioned). valence_1-3: the evaluation of that target, very negative to very positive (neutral: neither, or both in balance).",
  "other_name: the name of any target coded 'other' (several: separate with ;).",
  "emotion: the single dominant emotion; emotion_target_1-2: who or what it is aimed at (must be among target_1-3). none: no emotion, no emotion target.",
  "arousal: how activated the text is, very low (calm, flat) to very high (furious, ecstatic, alarmed); moderate in the middle. Rate it from the text, separately from the emotion: a text with no discrete emotion can still be agitated or emphatic.",
  "seeks_information: asks a question or for help. anti_ai_insult: an insult specific to AI or AI users (clanker, AI bros), not general insults.",
  "reasoning: optional, one or two sentences on any hard call.",
  "Dropdowns hold the allowed codes; the codebook sheet describes each one."))

wb <- createWorkbook()
addWorksheet(wb, "coding"); addWorksheet(wb, "instructions"); addWorksheet(wb, "codebook"); addWorksheet(wb, "lists")
writeData(wb, "coding", sheet, headerStyle = createStyle(textDecoration = "bold", wrapText = TRUE, valign = "top"))
writeData(wb, "instructions", instructions)
writeData(wb, "codebook", codebook)
for (j in seq_along(lists)) writeData(wb, "lists", setNames(data.frame(lists[[j]]), names(lists)[j]), startCol = j)
sheetVisibility(wb)[4] <- "hidden"

rows <- 2:(nrow(sheet) + 1)
for (c_ in names(list_col)) {
  j <- match(list_col[[c_]], names(lists)); n_ <- length(lists[[j]]) + 1
  ref <- sprintf("'lists'!$%s$2:$%s$%d", int2col(j), int2col(j), n_)
  dataValidation(wb, "coding", cols = match(c_, names(sheet)), rows = rows, type = "list", value = ref)
}
code_style <- createStyle(fgFill = "#FFF4D6", border = "TopBottomLeftRight", borderColour = "#D9D9D9", valign = "top")
addStyle(wb, "coding", code_style, rows = rows, cols = match(coding_cols, names(sheet)), gridExpand = TRUE)
addStyle(wb, "coding", createStyle(wrapText = TRUE, valign = "top"), rows = rows, cols = match(c("title", "text"), names(sheet)),
         gridExpand = TRUE)
setColWidths(wb, "coding", cols = seq_along(sheet), widths = c(5, 11, 16, 16, 8, 13, 30, 80, rep(15, length(coding_cols) - 1), 40))
freezePane(wb, "coding", firstRow = TRUE)
setColWidths(wb, "instructions", cols = 1, widths = 140)
setColWidths(wb, "codebook", cols = 1:5, widths = c(10, 22, 40, 28, 100))

root <- file.path(outputs_root, "hand_coding")
run_dir <- file.path(root, paste0(format(started, "%Y%m%d_%H%M%S"), "_", label))
dir.create(run_dir, recursive = TRUE)
saveWorkbook(wb, file.path(run_dir, "hand_coding.xlsx"))
write_excel_csv(sheet, file.path(run_dir, "hand_sample.csv"))
if (!is.null(blank_from)) {
  write_json(list(run = basename(run_dir), started = format(started, "%Y-%m-%dT%H:%M:%S"), command = c("20_hand_sample.R", args),
                  blank_from = src, texts = nrow(sample), codebook = codebook_file),
             file.path(run_dir, "sample_info.json"), auto_unbox = TRUE, pretty = TRUE)
  cat(sprintf("%d texts, coding columns blank -> %s\n", nrow(sample), file.path(run_dir, "hand_coding.xlsx")))
} else {
write_csv(report, file.path(run_dir, "cells.csv"))
write_json(list(
  run = basename(run_dir), started = format(started, "%Y-%m-%dT%H:%M:%S"), command = c("20_hand_sample.R", args),
  n_wanted = n_total, n_drawn = nrow(sample), cap = as.integer(cap), seed = seed, half = "measurement (1)",
  min_words = MIN_WORDS, cells_with_texts_wanted = nrow(cells), cells_short = sum(report$drawn < report$wanted),
  by_tier = as.list(table(sample$tier)), by_kind = as.list(table(sample$kind)), excluded_ids_file = exclude_path,
  codebook = codebook_file), file.path(run_dir, "sample_info.json"), auto_unbox = TRUE, pretty = TRUE)

short <- report[report$drawn < report$wanted, ]
cat(sprintf("%d texts drawn (%d wanted) -> %s\n", nrow(sample), n_total, file.path(run_dir, "hand_coding.xlsx")))
if (nrow(short)) cat(sprintf("%d cell(s) had too few eligible texts: see cells.csv\n", nrow(short)))
}
cat("Code in hand_coding.xlsx (sheet 'coding'); keep the file name or note it for 21_model_selection.R.\n")
