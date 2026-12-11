# 22_model_selection_round_2.R: model selection, round 2: codebook v2 against the revised hand codes.
# Provenance: COMM_5500_Project-Analysis scripts/06_model_selection_round_2.R (commit cfa247e), brought here on 11 Dec 2026. Unchanged apart from
# paths (one working folder, work_root, in place of source_root), script numbers and file names.
#
#   Rscript scripts/22_model_selection_round_2.R                        # both variants, every included model
#   Rscript scripts/22_model_selection_round_2.R --variants no-reasoning # only the variant the full run (23) uses
#   Rscript scripts/22_model_selection_round_2.R --only gpt-6-luna gemini-3.1-flash-lite claude-haiku-5-5
#   Rscript scripts/22_model_selection_round_2.R --score-only           # rescore saved responses, no calls
#
# Runs 21_model_selection.R, so both rounds call, score and choose in exactly the same way, with:
#   --codebook v2            docs/llm/LLM_Prompt_v2.md, config/llm_schema_v2.json, config/codebook_v2.csv
#   --coded <file>           default: the revised workbook of round 1's sample (hand_coding_revised.xlsx, recoded
#                            to codebook v2), in outputs/hand_coding/20261205_145926_n150_cap1000/
#   two variants (--variants both, the default):
#     reasoning              the prompt and schema as written: a reasoning field before each label (as round 1)
#     no-reasoning           the same rules and codes with no reasoning fields (docs/llm/LLM_Prompt_v2_no_reasoning.md):
#                            what the full run (23) sends, so the model is chosen as it will be used
#   Each variant is its own 21 run (outputs/model_selection/<time>_round2 and <time>_round2_no_reasoning); then a
#   side-by-side table, outputs/model_selection/<time>_round2_comparison.csv: each model's score and projected
#   full-run cost with and without reasoning.
#
# Every other option goes to 21 unchanged (--only, --iterations, --threshold, --score, --score-only, --max-items,
# --dry-run, --config, --models). Responses are saved by prompt version, so the two variants never mix with each
# other or with round 1, and an interrupted run resumes.
#
# Cost: each variant sends every hand-coded text to every included model --iterations times (default 3). Round 1
# (with reasoning) cost about $0.06 per text for all nine models, so about $27 for 150 texts x 3 runs; without
# reasoning the answers are shorter. --only cuts both (the two ceiling models are about two thirds of the cost).

args <- commandArgs(trailingOnly = TRUE)
take <- function(name, default = NULL) {               # an option of this script, removed from what goes to 21
  i <- which(args == paste0("--", name))
  if (!length(i)) return(default)
  v <- args[i + 1]; args <<- args[-c(i, i + 1)]; v
}
variants <- take("variants", "both")
if (!variants %in% c("both", "reasoning", "no-reasoning")) stop("--variants: both, reasoning or no-reasoning")
if (any(args %in% c("--codebook", "--no-reasoning", "--label", "--sample")))
  stop("22 sets --codebook, --label and the reasoning variant itself (use --variants); --sample: use 21")

here <- local({
  f <- sub("--file=", "", grep("--file=", commandArgs(FALSE), value = TRUE))
  if (length(f)) dirname(f[1]) else if (file.exists("scripts/21_model_selection.R")) "scripts" else "."
})
repo <- normalizePath(file.path(here, ".."))
if (!"--coded" %in% args) {
  cfg_path <- if ("--config" %in% args) args[which(args == "--config") + 1] else file.path(repo, "config", "paths.yaml")
  cfg <- if (file.exists(cfg_path)) yaml::read_yaml(cfg_path) else list()
  outputs_root <- if (!is.null(cfg$outputs_root)) cfg$outputs_root else file.path(repo, "outputs")
  coded <- file.path(outputs_root, "hand_coding", "20261205_145926_n150_cap1000", "hand_coding_revised.xlsx")
  if (!file.exists(coded)) stop("Not found: ", coded, "\nGive the revised hand codes with --coded <file>")
  args <- c(args, "--coded", coded)
}

run_variant <- function(v) {
  extra <- if (v == "no-reasoning") c("--no-reasoning", "--label", "round2_no_reasoning") else c("--label", "round2")
  cat(sprintf("\n==== Round 2, codebook v2, %s ====\n", if (v == "no-reasoning") "without reasoning" else "with reasoning"))
  out <- system2(file.path(R.home("bin"), "Rscript"), c(shQuote(file.path(here, "21_model_selection.R")),
                                                        shQuote(c(args, "--codebook", "v2", extra))),
                 stdout = "", stderr = "")
  if (!identical(out, 0L)) stop("21_model_selection.R stopped (", v, "): see the messages above")
}
todo <- if (variants == "both") c("reasoning", "no-reasoning") else variants
started <- format(Sys.time(), "%Y%m%d_%H%M%S")
for (v in todo) run_variant(v)

# Side by side, when both variants were scored (not after --dry-run, or a --sample-style run without hand codes)
if (length(todo) == 2 && !"--dry-run" %in% args) {
  cfg_path <- if ("--config" %in% args) args[which(args == "--config") + 1] else file.path(repo, "config", "paths.yaml")
  cfg <- if (file.exists(cfg_path)) yaml::read_yaml(cfg_path) else list()
  ms <- file.path(if (!is.null(cfg$outputs_root)) cfg$outputs_root else file.path(repo, "outputs"), "model_selection")
  latest <- function(lbl) {
    d <- list.dirs(ms, recursive = FALSE, full.names = TRUE)
    d <- d[grepl(paste0("^[0-9]{8}_[0-9]{6}_", lbl, "$"), basename(d)) & basename(d) >= started]
    if (length(d)) file.path(tail(sort(d), 1), "selection.csv") else NA_character_
  }
  f <- c(reasoning = latest("round2"), no_reasoning = latest("round2_no_reasoning"))
  if (all(!is.na(f)) && all(file.exists(f))) {
    rd <- function(x, sfx) {
      s <- read.csv(x, stringsAsFactors = FALSE)[, c("model", "score", "meets_threshold", "projected_full_run_batch", "chosen")]
      names(s)[-1] <- paste0(names(s)[-1], sfx); s
    }
    cmp <- merge(rd(f[["reasoning"]], "_reasoning"), rd(f[["no_reasoning"]], "_no_reasoning"), by = "model", all = TRUE)
    cmp$score_change <- cmp$score_no_reasoning - cmp$score_reasoning
    cmp <- cmp[order(cmp$projected_full_run_batch_no_reasoning), ]
    out <- file.path(ms, paste0(started, "_round2_comparison.csv"))
    write.csv(cmp, out, row.names = FALSE)
    cat("\n==== Round 2: with and without reasoning ====\n")
    show <- data.frame(model = cmp$model, score_reasoning = round(cmp$score_reasoning, 3),
                       score_no_reasoning = round(cmp$score_no_reasoning, 3), change = round(cmp$score_change, 3),
                       full_run_reasoning = round(cmp$projected_full_run_batch_reasoning),
                       full_run_no_reasoning = round(cmp$projected_full_run_batch_no_reasoning),
                       chosen_no_reasoning = cmp$chosen_no_reasoning)
    print(show, row.names = FALSE)
    cat("->", out, "\nThe full run (23) sends the no-reasoning variant: set its model in config/full_run.yaml.\n")
  }
}
