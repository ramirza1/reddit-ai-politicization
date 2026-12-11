# A fake full run in 23_full_classification.R's output format, for tests of 24_audit_full_run.R and 25_results.R.
# make_fake_full_run(dir, repo) writes classifications.parquet, targets.csv, topics.csv, cells.csv and run_info.json
# and returns the truth the tests check against.
#
# Design (known answers):
#   category tier: AI communities (N = 9,000 per period, 60 drawn: r/antiai and r/ChatGPT) and Tech (N = 6,000 per
#     period, 60 drawn: r/technology and r/gadgets), 5 periods.
#   focal tier: antiai, accelerate (AI communities), technology (Tech), jobs (Work and creative, no category cell);
#     comments (N 3,000) and posts (N 300); 5 periods; 30 drawn per cell.
#   Combined design: AI communities' remainder is 9,000 - 2 x 3,300 = 2,400 (r/ChatGPT texts), Tech's 6,000 - 3,300 =
#   2,700 (r/gadgets texts); category-tier r/antiai and r/technology texts are out of the frame.
#   Every AI-communities text about AI has topic coding_with_ai; no other text has it. truth_coding: its weighted
#   share among texts about AI per period, worked out here independently of scripts/full_run_data.R.
#   Series starts (subreddits.csv written beside the run): r/accelerate from 2024-01, so its cells before ChatGPT and
#   in Dec 2022-2023 (texts drawn, and one cell with nothing drawn) are out, and AI communities' N there is 5,700.
#   antiai's valence toward AI technology is -0.8, accelerate's +0.8, the rest 0; arousal 80 in antiai, 30 elsewhere.
#   One text has no valid answer; texts in Tech are 90% about AI, AI communities 70%.

make_fake_full_run <- function(dir, repo, seed = 3, starts = c(accelerate = "2024-01")) {
  suppressPackageStartupMessages({ library(dplyr); library(readr); library(arrow); library(jsonlite) })
  set.seed(seed)
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  periods <- c("before ChatGPT", "Dec 2022-2023", "2024", "2025", "2026 (Jan-Oct)")
  months <- c("2022-05", "2023-06", "2024-06", "2025-06", "2026-06")
  cb <- read_csv(file.path(repo, "config", "codebook_v2.csv"), show_col_types = FALSE)
  topics <- cb$code[cb$field == "topic"]; targets_all <- cb$code[cb$field == "target"]
  emotions <- cb$code[cb$field == "emotion"]
  cells <- bind_rows(
    expand.grid(group = c("AI communities", "Tech"), cell = periods, stringsAsFactors = FALSE) |>
      mutate(tier = "category", subreddit = "(all in the category)", kind = "posts and comments", cell_unit = "period",
             N = ifelse(group == "AI communities", 9000, 6000), allocation = 60L),
    expand.grid(group = c("antiai", "accelerate", "technology", "jobs"), kind = c("comments", "posts"), cell = periods,
                stringsAsFactors = FALSE) |>
      mutate(tier = "focal", subreddit = group, cell_unit = "period", N = ifelse(kind == "comments", 3000, 300), allocation = 30L)) |>
    mutate(wanted = allocation, candidates_measurement_half = allocation * 3L, drawn = allocation)
  cells$drawn[cells$tier == "focal" & cells$group == "jobs" & cells$kind == "posts" & cells$cell == "before ChatGPT"] <- 20L  # a short cell
  cells$drawn[cells$tier == "focal" & cells$group == "accelerate" & cells$kind == "posts" & cells$cell == "before ChatGPT"] <- 0L  # nothing drawn
  rows <- list(); k <- 0
  for (i in seq_len(nrow(cells))) {
    cl <- cells[i, ]
    for (j in seq_len(cl$drawn)) {
      k <- k + 1
      cat_ <- if (cl$tier == "category") cl$group else c(antiai = "AI communities", accelerate = "AI communities",
                                                           technology = "Tech", jobs = "Work and creative")[[cl$group]]
      sub_ <- if (cl$tier == "category") sample(if (cl$group == "Tech") c("technology", "gadgets") else c("antiai", "ChatGPT"), 1) else cl$group
      kind_ <- if (cl$kind == "posts and comments") sample(c("comment", "post"), 1, prob = c(.8, .2)) else sub("s$", "", cl$kind)
      p_rel <- if (cat_ == "AI communities") 0.7 else 0.9
      rows[[k]] <- tibble(id = sprintf("t1_%06d", k), row = k, subreddit = sub_, category = cat_, tier = cl$tier, group = cl$group,
                          kind = kind_, period = cl$cell, cell = cl$cell, month = months[match(cl$cell, periods)],
                          words = 40L, relevant = runif(1) < p_rel)
    }
  }
  x <- bind_rows(rows)
  x$valid <- TRUE; x$ok <- TRUE; x$valid[7] <- FALSE; x$ok[7] <- FALSE
  x$relevant[!x$valid] <- NA
  ai <- x$valid & x$relevant %in% TRUE
  x$topics <- NA_character_; x$n_topics <- NA_integer_; x$proposed_new_topic <- NA_character_
  x$emotion <- NA_character_; x$emotion_targets <- NA_character_; x$arousal <- NA_real_
  x$seeks_information <- NA; x$anti_ai_insult <- NA; x$targets <- NA_character_
  tg <- list(); tp <- list()
  for (i in which(ai)) {
    aic <- x$category[i] == "AI communities"
    tps <- unique(c(if (aic) "coding_with_ai" else character(), sample(setdiff(topics, "coding_with_ai"), sample(0:2, 1))))
    if (!length(tps)) { tps <- character(); x$proposed_new_topic[i] <- sample(c("AI in sports", "AI and pets"), 1) }
    x$topics[i] <- paste(tps, collapse = "; "); x$n_topics[i] <- length(tps)
    tps -> tp[[length(tp) + 1]]; names(tp)[length(tp)] <- x$id[i]
    ntg <- sample(0:3, 1, prob = c(.2, .5, .2, .1))
    tset <- if (ntg) unique(c("ai_technology", sample(setdiff(targets_all, "ai_technology"), ntg - 1))) else character()
    v_ai <- switch(x$group[i], antiai = -0.8, accelerate = 0.8, 0)
    if (ntg) tg[[length(tg) + 1]] <- tibble(id = x$id[i], target = tset,
                                            other_name = ifelse(tset == "other", "teachers", NA_character_),
                                            valence = ifelse(tset == "ai_technology", v_ai, round(runif(length(tset), -1, 1), 1)))
    x$targets[i] <- paste(tset, collapse = "; ")
    em <- if (ntg) sample(setdiff(emotions, "none"), 1) else "none"
    x$emotion[i] <- em; x$emotion_targets[i] <- if (em == "none") "" else "ai_technology"
    x$arousal[i] <- if (x$group[i] == "antiai") 80 else 30
    x$seeks_information[i] <- runif(1) < 0.1; x$anti_ai_insult[i] <- runif(1) < 0.02
  }
  x$problems <- NA_character_; x$problems[!x$valid] <- "failed: overloaded"
  x$stop <- "end_turn"; x$input_tokens <- 6000; x$cached_tokens <- 5000; x$output_tokens <- 150; x$chunk <- "b001"
  cls <- x |> select(id, row, subreddit, category, tier, group, kind, period, cell, month, words, chunk, ok, valid, problems,
                     relevant, topics, n_topics, proposed_new_topic, targets, emotion, emotion_targets, arousal,
                     seeks_information, anti_ai_insult, stop, input_tokens, cached_tokens, output_tokens)
  write_parquet(cls, file.path(dir, "classifications.parquet"))
  write_csv(bind_rows(tg), file.path(dir, "targets.csv"), na = "")
  write_csv(tibble(id = rep(names(tp), lengths(tp)), topic = unlist(tp)), file.path(dir, "topics.csv"))
  write_csv(cells |> select(tier, group, subreddit, kind, cell_unit, cell, N, allocation, wanted, candidates_measurement_half, drawn),
            file.path(dir, "cells.csv"))
  write_json(list(model = "claude-haiku-5-5", codebook = "config/codebook_v2.csv", texts = nrow(cls), input_tokens = 6000 * nrow(cls),
                  cached_tokens = 5000 * nrow(cls), output_tokens = 150 * nrow(cls), cost_at_batch_prices = 1.23),
             file.path(dir, "run_info.json"), auto_unbox = TRUE)
  subs_file <- file.path(dirname(dir), "subreddits.csv")
  write_csv(tibble(subreddit = c("antiai", "accelerate", "ChatGPT", "technology", "gadgets", "jobs"),
                   category = c("AI communities", "AI communities", "AI communities", "Tech", "Tech", "Work and creative"),
                   series_start = unname(c(starts, character(0))[c("antiai", "accelerate", "ChatGPT", "technology", "gadgets", "jobs")])),
            subs_file, na = "")
  # the truth under the combined design, worked out directly
  x$ai <- ai
  st <- starts[x$subreddit]; x <- x[is.na(st) | x$month >= st, ]                # before a series start: out
  focal <- x |> filter(tier == "focal", valid) |> group_by(group, kind, cell) |> mutate(w = (if (first(kind) == "comment") 3000 else 300) / n()) |> ungroup()
  remd <- x |> filter(tier == "category", valid, subreddit %in% c("ChatGPT", "gadgets")) |> group_by(group, cell) |>
    mutate(w = (if (first(group) == "AI communities") 2400 else 2700) / n()) |> ungroup()
  fr <- bind_rows(focal, remd)
  truth <- fr |> filter(ai) |> group_by(period) |>
    summarise(share_coding = sum(w[category == "AI communities"]) / sum(w), .groups = "drop")
  list(n = nrow(cls), n_valid = sum(cls$valid), n_ai = sum(ai), truth_coding = truth, subs_file = subs_file,
       weights_by_category = fr |> group_by(category, period) |> summarise(W = sum(w), .groups = "drop"))
}
