# 24_audit_full_run.R: checks on the full classification run (23) before any analysis.
# Provenance: COMM_5500_Project-Analysis scripts/08_audit_full_run.R (commit cfa247e), brought here on 11 Dec 2026. Unchanged apart from
# paths (one working folder, work_root, in place of source_root), script numbers and file names.
#
#   Rscript scripts/24_audit_full_run.R                  # the run in config/full_run.yaml
#   Rscript scripts/24_audit_full_run.R --run <folder>   # another run folder
#
# Counts are of the sample (unweighted) unless a column says weighted. Checks (analysis plan, 6 Dec):
#   1. texts and unique ids; answered, valid, failed
#   2. texts per cell, focal subreddit and category against the allocation (allocation, wanted, drawn, in the run)
#   3. AI relevance: whole AI communities vs keyword-matched communities (a precision check on the keyword filter),
#      by category, period, kind and focal subreddit
#   4. topics: texts about AI with at least one topic, topics per text, proposed new topics (and the rule that a
#      new topic is proposed only when no topic fits)
#   5. emotions: each emotion and none (adding to 100% of texts about AI); emotion targets per emotion; rule breaks
#   6. targets: texts by number of targets; a valence for every target; other_name for every "other"; share of texts
#      about AI evaluating each target
#   7. arousal for every text about AI; valence and arousal distributions (two figures)
#   8. flags: information seeking, anti-AI insults
#   9. missing data: not valid, not about AI, no target, emotion none, missing fields
#  10. the combined design (scripts/full_run_data.R): per category and period, its N, its focal subreddit-kinds' N,
#      the remainder and the texts that represent it; the weights add up to the category's N
# Writes <outputs_root>/audit/: audit.md (every check, with flags), one CSV per table, two figures. --subreddits: the
# subreddit config (series starts; default config/subreddits.csv).
#
# Packages: install.packages(c("arrow", "dplyr", "tidyr", "readr", "yaml", "jsonlite", "ggplot2"))

suppressPackageStartupMessages({ library(dplyr); library(tidyr); library(readr); library(ggplot2) })
args <- commandArgs(trailingOnly = TRUE)
opt <- function(name, default = NULL) { i <- which(args == paste0("--", name)); if (length(i)) args[i + 1] else default }
here <- local({ f <- sub("--file=", "", grep("--file=", commandArgs(FALSE), value = TRUE))
                if (length(f)) dirname(f[1]) else if (file.exists("scripts/helpers.R")) "scripts" else "." })
source(file.path(here, "helpers.R")); source(file.path(here, "full_run_data.R"))
repo <- find_repo("24_audit_full_run.R")
cfg <- yaml::read_yaml(opt("config", file.path(repo, "config", "paths.yaml")))
outputs_root <- if (!is.null(cfg$outputs_root)) cfg$outputs_root else file.path(repo, "outputs")
run_dir <- full_run_dir(repo, outputs_root, opt("run"))
fr <- load_full_run(run_dir, repo, opt("subreddits", file.path(repo, "config", "subreddits.csv")))
x <- fr$texts; cells <- fr$cells; tg <- fr$targets; tp <- fr$topics
expected_n <- as.integer(opt("expected", NA))
out <- file.path(outputs_root, "audit")                            # short: Windows cuts paths past 260 characters
dir.create(out, recursive = TRUE, showWarnings = FALSE)

md <- c(sprintf("# Audit of the full run: %s", basename(run_dir)), "",
        sprintf("Run folder: `%s`. Written %s by `scripts/24_audit_full_run.R`.", run_dir, format(Sys.time(), "%Y-%m-%d %H:%M")),
        "Counts are of the sample (unweighted) unless marked weighted. **FLAG** marks a check that failed.", "")
flags <- character()
say <- function(...) md <<- c(md, sprintf(...))
flag <- function(ok, text) { if (!isTRUE(ok)) flags <<- c(flags, text); if (isTRUE(ok)) "ok" else "**FLAG**" }
pct <- function(a, b) if (b > 0) sprintf("%.1f%%", 100 * a / b) else "n/a"
tbl <- function(d, name, digits = 3) {
  write_csv(d, file.path(out, paste0(name, ".csv")), na = "")
  d2 <- d |> mutate(across(where(is.double), ~ round(.x, digits)))
  hdr <- paste0("| ", paste(names(d2), collapse = " | "), " |")
  sep <- paste0("|", paste(rep("---", ncol(d2)), collapse = "|"), "|")
  rows <- apply(as.matrix(d2), 1, function(r) paste0("| ", paste(gsub("\\|", "\\\\|", ifelse(is.na(r), "", r)), collapse = " | "), " |"))
  md <<- c(md, "", hdr, sep, rows, "", sprintf("(`%s.csv`)", name), "")
}
rel <- x$valid %in% TRUE & x$relevant %in% TRUE
nrel <- sum(rel)

# 1. Texts
n <- nrow(x); nu <- n_distinct(x$id)
say("## 1. Texts and answers"); say("")
say("- Texts in the run: %s; unique ids: %s %s", format(n, big.mark = ","), format(nu, big.mark = ","), flag(n == nu, "duplicate ids"))
if (!is.na(expected_n)) say("- Expected %s: %s", format(expected_n, big.mark = ","), flag(n == expected_n, "text count differs from --expected"))
say("- Answered: %s; valid: %s (%s); without a valid answer: %s %s", format(sum(x$ok %in% TRUE), big.mark = ","),
    format(sum(x$valid %in% TRUE), big.mark = ","), pct(sum(x$valid %in% TRUE), n), sum(!x$valid %in% TRUE),
    flag(sum(!x$valid %in% TRUE) <= max(5, 1e-4 * n), "more texts without a valid answer than expected"))
if (any(!x$valid %in% TRUE)) tbl(x |> filter(!valid %in% TRUE) |> select(id, subreddit, tier, cell, ok, problems), "not_valid")
pr <- x |> filter(valid %in% TRUE, !is.na(problems)) |> separate_rows(problems, sep = ";\\s*") |> count(problems, name = "texts")
if (nrow(pr)) { say("- Valid answers that break a coding rule (kept; the field concerned may be unusable):"); tbl(pr, "rule_problems") }
if (length(fr$info)) say("- Tokens: %s input (%s cached), %s output; cost at batch prices $%s", format(fr$info$input_tokens, big.mark = ","),
                         format(fr$info$cached_tokens, big.mark = ","), format(fr$info$output_tokens, big.mark = ","), fr$info$cost_at_batch_prices)

# 2. Against the allocation
say(""); say("## 2. Texts against the allocation")
short <- cells |> filter(drawn < wanted)
mism <- cells |> filter(n_in_run != drawn)
say(""); say("- Cells: %d; wanted %s, drawn %s, in the run %s", nrow(cells), format(sum(cells$wanted), big.mark = ","),
             format(sum(cells$drawn), big.mark = ","), format(sum(cells$n_in_run), big.mark = ","))
say("- Every drawn text is in the run: %s", flag(nrow(mism) == 0, "cells whose texts in the run differ from those drawn"))
say("- Cells short of their allocation (too few eligible texts): %d, %s texts short", nrow(short), format(sum(short$wanted - short$drawn), big.mark = ","))
by_sub <- cells |> filter(tier == "focal") |> group_by(subreddit = group) |>
  summarise(cells = n(), cells_short = sum(drawn < wanted), allocation = sum(allocation), drawn = sum(drawn),
            in_run = sum(n_in_run), valid = sum(n_valid), .groups = "drop") |> mutate(share_drawn = drawn / allocation)
tbl(by_sub, "by_focal_subreddit")
by_cat <- cells |> filter(tier == "category") |> group_by(category = group) |>
  summarise(cells_short = sum(drawn < wanted), allocation = sum(allocation), drawn = sum(drawn), in_run = sum(n_in_run),
            valid = sum(n_valid), .groups = "drop") |> mutate(share_drawn = drawn / allocation)
tbl(by_cat, "by_category")
if (nrow(short)) tbl(short |> select(tier, group, kind, cell, N, allocation, wanted, candidates_measurement_half, drawn), "cells_short")
if (nrow(mism)) tbl(mism |> select(tier, group, kind, cell, drawn, n_in_run), "cells_mismatch")

# 3. AI relevance
say("## 3. AI relevance"); say("")
v <- x |> filter(valid %in% TRUE) |> mutate(scope = ifelse(category == WHOLE_CATEGORY, "whole AI communities", "keyword-matched communities"))
rel_tab <- function(d, by) d |> group_by(across(all_of(by))) |>
  summarise(texts = n(), about_ai = sum(relevant), share_about_ai = mean(relevant),
            weighted_share = if (any(!is.na(w))) sum((w * relevant)[!is.na(w)]) / sum(w[!is.na(w)]) else NA_real_, .groups = "drop")
say("Texts in keyword-matched communities passed the keyword filter, so their share about AI is a precision check on it;")
say("in whole AI communities every text was taken, so a lower share is expected. Weighted shares: the combined design")
say("(category-tier texts from focal subreddits are out of its frame). Category-tier texts are keyword matches, also in AI communities.")
tbl(rel_tab(v, c("scope")), "relevance_by_scope")
kw <- v |> filter(scope == "keyword-matched communities")
say("- Keyword-matched communities: %s about AI %s", pct(sum(kw$relevant), nrow(kw)),
    flag(nrow(kw) == 0 || mean(kw$relevant) >= 0.85, "under 85% of keyword-matched texts about AI: the keyword filter's precision"))
tbl(rel_tab(v, c("scope", "period")) |> arrange(scope, match(period, PERIOD_ORDER)), "relevance_by_scope_period")
tbl(rel_tab(v, c("scope", "kind")), "relevance_by_scope_kind")
tbl(rel_tab(filter(v, tier == "category"), c("category")) |> arrange(match(category, CATEGORY_ORDER)), "relevance_by_category")
tbl(rel_tab(filter(v, tier == "focal"), c("subreddit")) |> arrange(desc(share_about_ai)), "relevance_by_focal_subreddit")

# 4. Topics
say("## 4. Topics (texts about AI)"); say("")
r <- x[rel, ]
no_topic <- r$n_topics %in% 0
say("- Texts about AI: %s", format(nrel, big.mark = ","))
say("- With at least one topic: %s (%s)", format(sum(!no_topic), big.mark = ","), pct(sum(!no_topic), nrel))
say("- With no topic: %s, of which with a proposed new topic: %s; with neither: %s %s", format(sum(no_topic), big.mark = ","),
    format(sum(no_topic & !is.na(r$proposed_new_topic)), big.mark = ","), sum(no_topic & is.na(r$proposed_new_topic)),
    flag(sum(no_topic & is.na(r$proposed_new_topic)) <= 1e-3 * nrel, "texts about AI with neither a topic nor a proposed topic"))
say("- A proposed new topic beside listed topics (the prompt asks for null then): %s", format(sum(!no_topic & !is.na(r$proposed_new_topic)), big.mark = ","))
say("- Texts with a proposed new topic: %s (%s of texts about AI)", format(sum(!is.na(r$proposed_new_topic)), big.mark = ","),
    pct(sum(!is.na(r$proposed_new_topic)), nrel))
tbl(r |> count(topics_per_text = pmin(n_topics, 5)) |> mutate(topics_per_text = ifelse(topics_per_text == 5, "5+", as.character(topics_per_text)),
                                                            share = n / sum(n)), "topics_per_text")
known <- fr$codebook$code[fr$codebook$field == "topic"]
unk <- setdiff(unique(tp$topic), known)
say("- Topic codes not in the codebook: %s %s", if (length(unk)) paste(unk, collapse = ", ") else "none", flag(!length(unk), "unknown topic codes"))
tbl(tp |> count(topic, name = "texts") |> mutate(share_of_texts_about_ai = texts / nrel) |> arrange(desc(texts)), "topics_counts")
newt <- r |> filter(!is.na(proposed_new_topic)) |> mutate(t = tolower(trimws(proposed_new_topic))) |> count(t, name = "texts", sort = TRUE)
tbl(head(newt, 25) |> rename(proposed_new_topic = t), "proposed_new_topics_top25")

# 5. Emotions
say("## 5. Discrete emotions (texts about AI)"); say("")
em <- r |> mutate(emotion = ifelse(is.na(emotion), "(missing)", emotion)) |> count(emotion, name = "texts") |>
  mutate(share = texts / nrel) |> arrange(match(emotion, c(EMOTION_ORDER, "(missing)")))
say("- Emotions and none add up to every text about AI: %s %s", format(sum(em$texts[em$emotion != "(missing)"]), big.mark = ","),
    flag(!"(missing)" %in% em$emotion, "texts about AI without an emotion label"))
tbl(em, "emotions")
et <- r |> mutate(k = lengths(strsplit(ifelse(is.na(emotion_targets) | emotion_targets == "", "", emotion_targets), ";\\s*")))
tbl(et |> group_by(emotion) |> summarise(texts = n(), mean_emotion_targets = mean(k), share_no_target = mean(k == 0), .groups = "drop") |>
      arrange(match(emotion, EMOTION_ORDER)), "emotion_targets_per_emotion")
say("- Emotion none with an emotion target: %d %s", sum(et$emotion %in% "none" & et$k > 0), flag(sum(et$emotion %in% "none" & et$k > 0) == 0, "emotion none with a target"))
say("- A discrete emotion with no target: %s (%s of texts with an emotion)", format(sum(!et$emotion %in% "none" & et$k == 0), big.mark = ","),
    pct(sum(!et$emotion %in% "none" & et$k == 0), sum(!et$emotion %in% "none")))

# 6. Targets
say("## 6. Targets and valence (texts about AI)"); say("")
tbl(r |> count(targets = ifelse(n_targets >= 4, "4+", as.character(n_targets))) |> mutate(share = n / sum(n)), "targets_per_text")
say("- Targets with no valence: %d %s; valence outside -1 to 1: %d %s", sum(is.na(tg$valence)), flag(sum(is.na(tg$valence)) == 0, "targets without valence"),
    sum(abs(tg$valence) > 1, na.rm = TRUE), flag(sum(abs(tg$valence) > 1, na.rm = TRUE) == 0, "valence out of range"))
oth <- tg |> filter(target == "other")
say("- 'other' targets without other_name: %d of %d %s", sum(is.na(oth$other_name) | oth$other_name == ""), nrow(oth),
    flag(sum(is.na(oth$other_name) | oth$other_name == "") <= 0.01 * max(1, nrow(oth)), "other targets without a name"))
tr <- fr$targets_raw
say("- A target listed twice in one text: %d (averaged into one valence in the analysis)", sum(duplicated(tr[c("id", "target", "other_name")])))
tbl(tg |> group_by(target) |> summarise(texts = n_distinct(id), share_of_texts_about_ai = n_distinct(id) / nrel,
                                        mean_valence = mean(valence, na.rm = TRUE), .groups = "drop") |> arrange(desc(texts)), "targets_share")
tbl(oth |> mutate(other_name = tolower(trimws(other_name))) |> count(other_name, sort = TRUE) |> head(25), "other_targets_top25")

# 7. Arousal and valence distributions
say("## 7. Arousal and valence"); say("")
say("- Texts about AI without arousal: %d %s; outside 0-100: %d", sum(is.na(r$arousal)), flag(sum(is.na(r$arousal)) == 0, "texts about AI without arousal"),
    sum(r$arousal < 0 | r$arousal > 100, na.rm = TRUE))
q <- function(v) { v <- v[!is.na(v)]; c(n = length(v), mean = mean(v), sd = sd(v), quantile(v, c(0, .1, .25, .5, .75, .9, 1))) }
tbl(as_tibble(rbind(arousal = q(r$arousal), text_valence = q(r$text_valence), target_valence = q(tg$valence),
                    valence_ai_technology = q(r$valence_ai_technology)), rownames = "measure"), "distributions")
th <- theme_minimal(base_size = 9) + theme(panel.grid.minor = element_blank(), plot.title.position = "plot")
p1 <- ggplot(r, aes(arousal)) + geom_histogram(binwidth = 5, boundary = 0, fill = "#3B6E8F", colour = "white", linewidth = 0.2) +
  scale_y_continuous(labels = scales::label_number(scale_cut = scales::cut_short_scale())) +
  labs(title = "Arousal of texts about AI (sample, unweighted)", x = "Arousal (0-100)", y = "Texts") + th
ggsave(file.path(out, "arousal_distribution.png"), p1, width = 6, height = 3.4, dpi = 300, bg = "white")
p2 <- ggplot(tg, aes(valence)) + geom_histogram(binwidth = 0.1, boundary = -1, fill = "#8F5A3B", colour = "white", linewidth = 0.2) +
  facet_wrap(~ ifelse(target == "ai_technology", "Toward AI technology", "Toward every other target"), ncol = 1, scales = "free_y") +
  scale_y_continuous(labels = scales::label_number(scale_cut = scales::cut_short_scale())) +
  labs(title = "Valence of each evaluated target (sample, unweighted)", x = "Valence (-1 to 1)", y = "Targets") + th
ggsave(file.path(out, "valence_distribution.png"), p2, width = 6, height = 4.6, dpi = 300, bg = "white")
say("Figures: `arousal_distribution.png`, `valence_distribution.png`."); say("")

# 8. Flags
say("## 8. Flags (texts about AI)"); say("")
say("- Information seeking: %s (%s)", format(sum(r$seeks_information %in% TRUE), big.mark = ","), pct(sum(r$seeks_information %in% TRUE), nrel))
say("- Anti-AI insults: %s (%s)", format(sum(r$anti_ai_insult %in% TRUE), big.mark = ","), pct(sum(r$anti_ai_insult %in% TRUE), nrel))

# 9. Missing data
say("## 9. Missing data, by reason"); say("")
miss <- tibble(
  reason = c("no valid answer (failed or invalid)", "not about AI", "about AI: no topic and no proposed topic",
             "about AI: no evaluated target (no valence)", "about AI: emotion none", "about AI: arousal missing"),
  texts = c(sum(!x$valid %in% TRUE), sum(x$valid %in% TRUE & x$relevant %in% FALSE), sum(no_topic & is.na(r$proposed_new_topic)),
            sum(r$n_targets == 0), sum(r$emotion %in% "none"), sum(is.na(r$arousal))),
  of = c(n, sum(x$valid %in% TRUE), nrel, nrel, nrel, nrel)) |> mutate(share = texts / of)
tbl(miss, "missing_data")

# 10. The combined design
say("## 10. The combined design (weights)"); say("")
say("Focal subreddits' posts and comments are represented by their focal cells; the rest of each category, per period,")
say("by the category-tier texts from its other subreddits (N_remainder = N_category - N_focal). The weights of each")
say("category and period should add up to N_represented: N_category, less any focal cell or remainder with no valid text.")
dz <- fr$design |> arrange(match(category, CATEGORY_ORDER), match(period, PERIOD_ORDER))
tbl(dz |> select(category, period, N_category, N_out_of_window, N_focal, N_focal_unrepresented, N_remainder,
                 remainder_texts = rem_valid, N_represented, weights_total), "design", digits = 0)
oow <- fr$cells |> filter(out_of_window)
say("- Before a subreddit's series start (config/subreddits.csv), left out: %d focal cell(s) (%s population texts; drawn %d) and %d text(s) in the run",
    nrow(oow), format(sum(oow$N), big.mark = ","), sum(oow$drawn), sum(x$before_start))
if (nrow(oow)) tbl(oow |> select(group, kind, cell, N, drawn), "cells_before_series_start", digits = 0)
unrep <- dz |> filter(remainder_unrepresented)
unrep_total <- sum(unrep$N_remainder) + sum(dz$N_focal_unrepresented)
say("- Population texts in strata with no valid text (focal cells with nothing drawn, remainders with no texts): %s of %s (%s) %s",
    format(round(unrep_total), big.mark = ","), format(round(sum(pmax(dz$N_category, dz$N_focal))), big.mark = ","),
    sprintf("%.3f%%", 100 * unrep_total / sum(pmax(dz$N_category, dz$N_focal))),
    flag(unrep_total <= 0.001 * sum(pmax(dz$N_category, dz$N_focal)), "more than 0.1% of the population unrepresented"))
off <- dz |> filter(abs(weights_total - N_represented) > pmax(1, 1e-6 * N_represented))
say("- Weights add up to the represented population in every category and period: %s",
    flag(nrow(off) == 0, "weights do not add up to the represented population"))
if (nrow(off)) tbl(off |> select(category, period, N_category, N_focal, N_focal_unrepresented, N_remainder, N_represented, weights_total), "design_off", digits = 0)
say("- Category-tier texts from focal subreddit-kinds (out of the frame): %s", format(sum(x$tier == "category" & !x$in_frame), big.mark = ","))
say("- Texts in the frame: %s; their weights total %s (population AI texts)", format(sum(x$in_frame), big.mark = ","),
    format(round(sum(x$w, na.rm = TRUE)), big.mark = ","))

md <- c(md[1:4], "", "## Summary", "", if (length(flags)) paste0("- **FLAG**: ", unique(flags)) else "- Every check passed.", "", md[-(1:4)])
writeLines(md, file.path(out, "audit.md"))
cat(sprintf("%s texts, %s valid, %s about AI; %d flag(s)\n", format(n, big.mark = ","), format(sum(x$valid %in% TRUE), big.mark = ","),
            format(nrel, big.mark = ","), length(unique(flags))))
if (length(flags)) cat(paste0("  FLAG: ", unique(flags), "\n"), sep = "")
cat("->", file.path(out, "audit.md"), "\n")
