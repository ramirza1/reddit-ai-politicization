# Tests for 24_audit_full_run.R, 25_results.R and scripts/full_run_data.R on a fake full run (tests/fake_full_run.R).
#   Rscript tests/test_audit_results.R          from the repo folder (set RESULTS_TEST_DIR to keep the outputs)

suppressPackageStartupMessages({ library(dplyr); library(readr) })
# Windows: temporary paths with forward slashes (they are written into YAML, where a backslash starts an escape),
# every argument to Rscript quoted (the repo path has spaces and commas), and no `env` (system2 sets it only on Unix)
tempdir <- function(...) chartr("\\", "/", base::tempdir(...))
system2 <- function(command, args = character(), ..., env = character())
  base::system2(command, shQuote(args), ..., env = if (.Platform$OS.type == "windows") character() else env)
repo <- normalizePath(if (file.exists("scripts/24_audit_full_run.R")) "." else "..")
source(file.path(repo, "tests", "fake_full_run.R"))
source(file.path(repo, "scripts", "helpers.R")); source(file.path(repo, "scripts", "full_run_data.R"))
fails <- 0
check <- function(label, ok) { cat(if (isTRUE(ok)) "ok  " else "FAIL", label, "\n"); if (!isTRUE(ok)) fails <<- fails + 1 }
tmp <- Sys.getenv("RESULTS_TEST_DIR", file.path(tempdir(), "results_test"))
unlink(tmp, recursive = TRUE); dir.create(tmp, recursive = TRUE)
run_dir <- file.path(tmp, "outputs", "full_run", "claude-haiku-5-5_v2_no_reasoning")
truth <- make_fake_full_run(run_dir, repo)
cfg <- file.path(tmp, "paths.yaml"); writeLines(sprintf('outputs_root: "%s"', file.path(tmp, "outputs")), cfg)

# 1. Weights and the estimator
fr <- load_full_run(run_dir, repo, truth$subs_file)
x <- fr$texts
wsum <- x |> filter(!is.na(w)) |> group_by(stratum) |> summarise(W = sum(w), N = first(N), .groups = "drop")
check("weights: N / valid answers, summing to N in every stratum; none for invalid or out-of-frame texts",
      isTRUE(all.equal(wsum$W, wsum$N)) && all(is.na(x$w[!x$valid | !x$in_frame])))
wc <- x |> filter(!is.na(w)) |> group_by(category, period) |> summarise(W = sum(w), .groups = "drop") |>
  left_join(truth$weights_by_category, by = c("category", "period"), suffix = c("", "_truth"))
check("combined design: weights as worked out (AI communities 9,000, 5,700 before r/accelerate's series start; Tech 6,000; Work and creative 3,300)",
      isTRUE(all.equal(wc$W, wc$W_truth)) &&
        all(abs(wc$W[wc$category == "AI communities"] - ifelse(wc$period[wc$category == "AI communities"] %in% c("before ChatGPT", "Dec 2022-2023"), 5700, 9000)) < 1e-6) &&
        all(abs(wc$W[wc$category == "Tech"] - 6000) < 1e-6) && all(abs(wc$W[wc$category == "Work and creative"] - 3300) < 1e-6))
check("combined design: category-tier r/antiai and r/technology texts out of the frame, r/ChatGPT and r/gadgets in",
      all(!x$in_frame[x$tier == "category" & x$subreddit %in% c("antiai", "technology")]) &&
        all(x$in_frame[x$tier == "category" & x$subreddit %in% c("ChatGPT", "gadgets")]))
d <- filter(x, in_frame) |> mutate(coding = ifelse(relevant %in% TRUE, as.numeric(grepl("coding_with_ai", topics)), NA))
est <- west(d, "coding", by = "period", domain = d$relevant %in% TRUE) |> left_join(truth$truth_coding, by = "period")
check("weighted share = the population share worked out directly, in every period",
      isTRUE(all.equal(est$est, est$share_coding, tolerance = 1e-9)) && all(est$est > 0.25))
check("interval: positive standard error, contains the estimate", all(est$se > 0) && all(est$lo < est$est & est$hi > est$est))
cst <- west(tibble(y = c(1, 0, 1, 0), w = 1, stratum = "a"), "y")
check("estimator on a simple random sample: mean 0.5, se = sqrt(var/n)", abs(cst$est - 0.5) < 1e-12 &&
        abs(cst$se - sqrt(var(c(1, 0, 1, 0)) / 4)) < 1e-12)
check("text valence: the mean of the text's targets; AI technology valence by subreddit as built",
      all(abs(x$valence_ai_technology[x$group == "antiai" & !is.na(x$valence_ai_technology)] + 0.8) < 1e-12) &&
        all(abs(x$valence_ai_technology[x$group == "accelerate" & !is.na(x$valence_ai_technology)] - 0.8) < 1e-12))

dup_dir <- file.path(tmp, "dup_run"); dir.create(dup_dir)
invisible(file.copy(list.files(run_dir, full.names = TRUE), dup_dir))
t0 <- read_csv(file.path(dup_dir, "targets.csv"), show_col_types = FALSE, col_types = cols(id = "c", target = "c", other_name = "c"))
one <- t0[t0$target == "ai_technology", ][1, ]
write_csv(bind_rows(t0, mutate(one, valence = one$valence + 0.2)), file.path(dup_dir, "targets.csv"), na = "")
frd <- load_full_run(dup_dir, repo, truth$subs_file)
r1 <- frd$targets[frd$targets$id == one$id & frd$targets$target == "ai_technology", ]
check("a target listed twice in a text: one row, the mean valence, times_listed 2",
      nrow(r1) == 1 && abs(r1$valence - (one$valence + 0.1)) < 1e-9 && r1$times_listed == 2 &&
        nrow(frd$targets_raw) == nrow(t0) + 1)

# 2. The audit
run_r <- function(script, ...) system2(file.path(R.home("bin"), "Rscript"), c(file.path(repo, "scripts", script), "--config", cfg,
                                                                   "--subreddits", truth$subs_file, ...),
                                        stdout = TRUE, stderr = TRUE, env = "LC_ALL=C.UTF-8")
a <- run_r("24_audit_full_run.R", "--expected", truth$n)
if (!is.null(attr(a, "status"))) cat(a, sep = "\n")
ad <- file.path(tmp, "outputs", "audit")
md <- if (file.exists(file.path(ad, "audit.md"))) readLines(file.path(ad, "audit.md")) else ""
check("audit runs and writes audit.md", is.null(attr(a, "status")) && length(md) > 50)
check("audit: counts", any(grepl(sprintf("Texts in the run: %s; unique ids: %s ok", format(truth$n, big.mark = ","),
                                         format(truth$n, big.mark = ",")), md, fixed = TRUE)) &&
        any(grepl(sprintf("valid: %s", format(truth$n_valid, big.mark = ",")), md, fixed = TRUE)))
check("audit: the short cells are reported", any(grepl("Cells short of their allocation (too few eligible texts): 2, 40 texts short", md, fixed = TRUE)))
bs <- read_csv(file.path(ad, "by_focal_subreddit.csv"), show_col_types = FALSE)
check("audit: per subreddit, r/jobs has 1 short cell and 290 of 300 drawn", bs$cells_short[bs$subreddit == "jobs"] == 1 &&
        bs$drawn[bs$subreddit == "jobs"] == 290 && all(bs$cells_short[!bs$subreddit %in% c("jobs", "accelerate")] == 0))
rs <- read_csv(file.path(ad, "relevance_by_scope.csv"), show_col_types = FALSE)
check("audit: relevance higher in keyword-matched communities than whole AI communities (as built: 0.9 vs 0.7)",
      rs$share_about_ai[rs$scope == "keyword-matched communities"] > rs$share_about_ai[rs$scope == "whole AI communities"])
emo <- read_csv(file.path(ad, "emotions.csv"), show_col_types = FALSE)
check("audit: emotions and none add up to every text about AI", sum(emo$texts) == truth$n_ai && abs(sum(emo$share) - 1) < 1e-9)
miss <- read_csv(file.path(ad, "missing_data.csv"), show_col_types = FALSE)
check("audit: missing data by reason (1 text without a valid answer)", miss$texts[1] == 1)
check("audit: no false flags on clean fake data (the empty cell is before r/accelerate's start, so out)", any(grepl("Every check passed", md)))
check("audit: cells and texts before a series start reported (4 cells; accelerate's texts in 2022-2023)",
      any(grepl("Before a subreddit's series start (config/subreddits.csv), left out: 4 focal cell(s) (6,600 population texts; drawn 90)", md, fixed = TRUE)))
dz <- read_csv(file.path(ad, "design.csv"), show_col_types = FALSE)
check("audit: design table; weights add up to the represented population; N out of window taken off the category",
      any(grepl("Weights add up to the represented population in every category and period: ok", md, fixed = TRUE)) &&
        sum(dz$N_focal_unrepresented) == 0 && sum(dz$N_out_of_window) == 6600 &&
        all(dz$N_category[dz$category == "AI communities" & dz$period %in% c("before ChatGPT", "Dec 2022-2023")] == 5700))
check("audit figures", file.exists(file.path(ad, "arousal_distribution.png")) && file.exists(file.path(ad, "valence_distribution.png")))

# 3. The results
r <- run_r("25_results.R")
if (!is.null(attr(r, "status"))) cat(tail(r, 30), sep = "\n")
rd <- file.path(tmp, "outputs")
check("results run", is.null(attr(r, "status")))
tpt <- read_csv(file.path(rd, "tables", "topics_by_period.csv"), show_col_types = FALSE) |>
  filter(topic == "coding_with_ai", scope == "All communities") |> left_join(truth$truth_coding, by = "period")
check("results: weighted topic share by period equals the truth", nrow(tpt) == 5 && isTRUE(all.equal(tpt$est, tpt$share_coding, tolerance = 1e-9)))
tov <- read_csv(file.path(rd, "tables", "topics_overall.csv"), show_col_types = FALSE)
check("results: overall topic table has every topic for both scopes, with an interval and an unweighted n",
      nrow(tov) == 2 * sum(fr$codebook$field == "topic") && all(c("est", "lo", "hi", "n") %in% names(tov)) &&
        setequal(tov$scope, c("All communities", "Outside AI communities")))
va <- read_csv(file.path(rd, "tables", "valence_arousal_by_focal_subreddit.csv"), show_col_types = FALSE)
check("results: AI technology valence by focal subreddit as built (antiai -0.8, accelerate +0.8)",
      abs(va$valence_ai_technology[va$subreddit == "antiai"] + 0.8) < 1e-9 && abs(va$valence_ai_technology[va$subreddit == "accelerate"] - 0.8) < 1e-9 &&
        abs(va$arousal[va$subreddit == "antiai"] - 80) < 1e-9)
em2 <- read_csv(file.path(rd, "tables", "emotions_overall.csv"), show_col_types = FALSE)
check("results: emotion shares (weighted) add up to 100% of texts about AI", abs(sum(em2$est) - 1) < 1e-9)
figs <- list.files(file.path(rd, "figures"), "\\.png$")
check(sprintf("results: figures written (%d)", length(figs)), length(figs) == 31 && all(c("R01b_topics_top10.png", "R07b_topics_antiai_lines.png") %in% figs))
check("results: the index lists every table and figure; figures named R*, short enough for Windows",
      file.exists(file.path(rd, "results_index.md")) && all(startsWith(figs, "R")) && max(nchar(figs)) <= 52 &&
        all(vapply(figs, function(f) any(grepl(f, readLines(file.path(rd, "results_index.md")), fixed = TRUE)), TRUE)))

cat(if (fails) sprintf("%d test(s) failed\n", fails) else "All tests passed.\n")
quit(status = if (fails) 1 else 0)
