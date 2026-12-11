# Tests for 27_spillover.R on the fake full run (tests/fake_full_run.R), with r/jobs relabelled a political subreddit
# so that both kinds of space exist. Every estimate is checked against a direct computation from the weights.
#   Rscript tests/test_spillover.R          from the repo folder (set SPILLOVER_TEST_DIR to keep the outputs)

suppressPackageStartupMessages({ library(dplyr); library(readr); library(arrow) })
# Windows: temporary paths with forward slashes (they are written into YAML, where a backslash starts an escape),
# every argument to Rscript quoted (the repo path has spaces and commas), and no `env` (system2 sets it only on Unix)
tempdir <- function(...) chartr("\\", "/", base::tempdir(...))
system2 <- function(command, args = character(), ..., env = character())
  base::system2(command, shQuote(args), ..., env = if (.Platform$OS.type == "windows") character() else env)
repo <- normalizePath(if (file.exists("scripts/27_spillover.R")) "." else "..")
source(file.path(repo, "tests", "fake_full_run.R"))
source(file.path(repo, "scripts", "helpers.R")); source(file.path(repo, "scripts", "full_run_data.R"))
fails <- 0
check <- function(label, ok) { cat(if (isTRUE(ok)) "ok  " else "FAIL", label, "\n"); if (!isTRUE(ok)) fails <<- fails + 1 }
tmp <- Sys.getenv("SPILLOVER_TEST_DIR", file.path(tempdir(), "spillover_test"))
unlink(tmp, recursive = TRUE); dir.create(tmp, recursive = TRUE)
run_dir <- file.path(tmp, "outputs", "full_run", "claude-haiku-5-5_v2_no_reasoning")
truth <- make_fake_full_run(run_dir, repo)
cls <- read_parquet(file.path(run_dir, "classifications.parquet"), mmap = FALSE)   # not mapped: Windows locks a mapped file, and it is rewritten below
cls$category[cls$subreddit == "jobs"] <- "Politics: general"                  # r/jobs stands in for a political subreddit
write_parquet(cls, file.path(run_dir, "classifications.parquet"))
cfg <- file.path(tmp, "paths.yaml"); writeLines(sprintf('outputs_root: "%s"', file.path(tmp, "outputs")), cfg)

r <- system2(file.path(R.home("bin"), "Rscript"), c(file.path(repo, "scripts", "27_spillover.R"), "--config", cfg,
                                                     "--subreddits", truth$subs_file, "--min-n", "5"),
             stdout = TRUE, stderr = TRUE, env = "LC_ALL=C.UTF-8")
if (!is.null(attr(r, "status"))) cat(tail(r, 30), sep = "\n")
check("27_spillover runs", is.null(attr(r, "status")))
od <- file.path(tmp, "outputs", "spillover")

# the truth, straight from the weights
pol_topics <- c("law_regulation", "data_centers", "labor_automation", "economy_capitalism", "privacy_surveillance", "military_security")
fr <- load_full_run(run_dir, repo, truth$subs_file)
x <- fr$texts |> filter(in_frame, !is.na(w)) |>
  mutate(ai = relevant %in% TRUE,
         politicized = sapply(strsplit(coalesce(topics, ""), ";\\s*"), function(p) any(p %in% pol_topics)),
         national = grepl("national_politics", coalesce(topics, "")),
         space = ifelse(broad == "Politics", "Political subreddits", broad))
wmean <- function(d, v) sum(d$w * d[[v]]) / sum(d$w)

sh <- read_csv(file.path(od, "shares.csv"), show_col_types = FALSE)
t24 <- x |> filter(ai, space == "Tech", period == "2024")
e <- sh |> filter(space == "Tech", period == "2024", measure == "politicized")
check("share: politicized share of texts about AI in Tech, 2024, as computed from the weights",
      nrow(e) == 1 && abs(e$est - wmean(t24, "politicized")) < 1e-9 && e$lo < e$est && e$hi > e$est)
p24 <- x |> filter(ai, space == "Political subreddits", period == "2024")
e <- sh |> filter(space == "Political subreddits", period == "2024", measure == "national_politics")
check("share: national politics in political subreddits, 2024", nrow(e) == 1 && abs(e$est - wmean(p24, "national")) < 1e-9)
np <- x |> filter(ai, space %in% c("Tech", "State and local", "Environment", "Work and creative", "AskReddit"), period == "2025")
e <- sh |> filter(space == "Non-political subreddits", period == "2025", measure == "politicized")
check("share: pooled non-political subreddits (here Tech only), 2025", nrow(e) == 1 && abs(e$est - wmean(np, "politicized")) < 1e-9)
ad <- sh |> filter(measure %in% c("either", "non_political")) |> group_by(space, period) |> summarise(t = sum(est), k = n(), .groups = "drop")
check("share: any political topic + none add up to 100% in every space and period", all(ad$k == 2) && all(abs(ad$t - 1) < 1e-9))
pn <- sh |> filter(measure == "politicized", space %in% c("Non-political subreddits", "Tech")) |>
  select(space, period, n) |> tidyr::pivot_wider(names_from = space, values_from = n)
check("share: AI communities in the tables, not in the pooled non-political space (here pooled = Tech exactly)",
      any(sh$space == "AI communities") && all(pn$`Non-political subreddits` == pn$Tech))

ch <- read_csv(file.path(od, "changes.csv"), show_col_types = FALSE)
c1 <- ch |> filter(space == "Tech", measure == "politicized", from == "2024")
s1 <- sh |> filter(space == "Tech", measure == "politicized", period %in% c("2024", "2026 (Jan-Oct)")) |> arrange(period)
c5 <- ch |> filter(space == "Tech", measure == "politicized", from == "2025")
s5 <- sh |> filter(space == "Tech", measure == "politicized", period == "2025")
check("change 2025 -> 2026 in the table", nrow(c5) == 1 && abs(c5$change - (s1$est[2] - s5$est)) < 1e-9)
check("change 2024 -> 2026: difference of the shares, se from both periods",
      nrow(c1) == 1 && abs(c1$change - (s1$est[2] - s1$est[1])) < 1e-9 && abs(c1$se - sqrt(sum(s1$se^2))) < 1e-9)

vo <- read_csv(file.path(od, "volume.csv"), show_col_types = FALSE)
v1 <- vo |> filter(space == "Tech", period == "2024", measure == "texts about AI")
check("volume: estimated texts about AI = sum of the weights of texts about AI", nrow(v1) == 1 &&
        abs(v1$est - round(sum(t24$w))) <= 1 && v1$lo < v1$est)
v2 <- vo |> filter(space == "Tech", period == "2024", measure == "politicized")
check("volume: politicized texts = weighted sum", nrow(v2) == 1 && abs(v2$est - round(sum(t24$w * t24$politicized))) <= 1)

lo <- read_csv(file.path(od, "location.csv"), show_col_types = FALSE)
d <- x |> filter(ai, period == "2024", space %in% c("Political subreddits", "Tech"), politicized)
l1 <- lo |> filter(period == "2024", measure == "politicized")
check("location: share of politicized texts about AI that are in non-political subreddits, from the weights",
      nrow(l1) == 1 && abs(l1$share_in_non_political - sum(d$w[d$space == "Tech"]) / sum(d$w)) < 1e-9)
d0 <- x |> filter(ai, period == "2024", space %in% c("Political subreddits", "Tech"))
l0 <- lo |> filter(period == "2024", measure == "all texts about AI")
check("location: over all texts about AI", nrow(l0) == 1 &&
        abs(l0$share_in_non_political - sum(d0$w[d0$space == "Tech"]) / sum(d0$w)) < 1e-9)
dn <- filter(d0, !politicized, !national)
lb <- lo |> filter(period == "2024", measure == "non-political texts about AI (baseline)")
check("location: the baseline, texts about AI neither politicized nor national politics", nrow(lb) == 1 &&
        abs(lb$share_in_non_political - sum(dn$w[dn$space == "Tech"]) / sum(dn$w)) < 1e-9)
check("figures", all(file.exists(file.path(od, c("S1_politicized_share.png", "S2_location.png", "S3_topics_by_space.png")))))
check("console summary", any(grepl("Non-political subreddits", r)) && any(grepl("In non-political subreddits", r)))

cat(if (fails) sprintf("\n%d FAILED\n", fails) else "\nAll spillover tests passed.\n")
quit(status = if (fails) 1 else 0)
