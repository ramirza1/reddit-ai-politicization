# 27_spillover.R: does politicized talk about AI spill into non-political subreddits while political subreddits
# Provenance: COMM_5500_Project-Analysis scripts/12_spillover.R (commit cfa247e), brought here on 11 Dec 2026. Unchanged apart from
# paths (one working folder, work_root, in place of source_root), script numbers and file names.
# quieten? Weighted estimates from the full classification run (23), for the networks paper.
#
#   Rscript scripts/27_spillover.R                       # the run in config/full_run.yaml
#   Rscript scripts/27_spillover.R --run <folder>        # another run folder;  --min-n 30: estimates shown
#   Rscript scripts/27_spillover.R --politicized law_regulation,data_centers,...   # another set of topics
#
# The question: activity in political subreddits fell after 2024 (18_political_drift.py);
# is talk about AI framed in political terms (regulation, data centers, jobs, the economy, surveillance, the
# military) at the same time growing in subreddits that are not about politics? Two kinds of political talk:
#   politicized      a text about AI with at least one of the --politicized topics (default below): AI as a matter of
#                    public policy or contested interests, without naming politicians or parties
#   national politics  the national_politics topic: politicians, parties, elections (overtly political)
# Spaces (the allocation's categories): political subreddits (Politics: general, ideological, partisan, and
# cross-partisan Q&A); non-political subreddits, pooled and one by one: Tech, State and local, Environment, Work and
# creative, AskReddit. AI communities are shown in the tables, but left out of the pooled spaces and the location
# shares: their population counts every text, the others' only keyword-matched ones.
#
# Weighting and intervals as in 25_results.R (scripts/full_run_data.R: the combined design, each text weighted to
# its stratum's population, Taylor-linearised 95% intervals over the strata). Shares are of texts about AI (valid
# and relevant). Totals are estimated numbers of texts about AI in the population (keyword-matched texts, judged
# about AI by the model). Periods are sampled separately, so a change between two periods has the standard error
# sqrt(se1^2 + se2^2).
#
# Writes <outputs_root>/spillover/:
#   shares.csv      space, period, measure (politicized, national_politics, either, and each politicized topic):
#                   share of texts about AI, se, lo, hi, n (unweighted texts about AI)
#   changes.csv     space, measure: the change in the share to 2026 from Dec 2022-2023, from 2024 (an election year:
#                   political subreddits' national politics inflated) and from 2025, with its interval
#   volume.csv      space, period: estimated texts about AI, politicized ones and national-politics ones (totals, with
#                   intervals)
#   location.csv    period, measure: of all politicized (or national-politics) texts about AI in political and
#                   non-political subreddits, the share in non-political ones. The baseline is non-political texts
#                   about AI (neither politicized nor national politics): political talk about AI found in
#                   non-political subreddits more often than that, or increasingly so, has moved there beyond what
#                   the growth of AI talk itself would give. "All texts about AI" is in the table too.
#   S1_politicized_share.png, S2_location.png, S3_topics_by_space.png, run_info.json
# Estimates on fewer than --min-n texts are left out of the figures (kept in the tables).
#
# Packages: install.packages(c("arrow", "dplyr", "tidyr", "readr", "yaml", "jsonlite", "ggplot2", "scales"))

suppressPackageStartupMessages({ library(dplyr); library(tidyr); library(readr); library(ggplot2) })
args <- commandArgs(trailingOnly = TRUE)
opt <- function(name, default = NULL) { i <- which(args == paste0("--", name)); if (length(i)) args[i + 1] else default }
here <- local({ f <- sub("--file=", "", grep("--file=", commandArgs(FALSE), value = TRUE))
                if (length(f)) dirname(f[1]) else if (file.exists("scripts/helpers.R")) "scripts" else "." })
source(file.path(here, "helpers.R")); source(file.path(here, "full_run_data.R"))
repo <- find_repo("27_spillover.R")
cfg <- yaml::read_yaml(opt("config", file.path(repo, "config", "paths.yaml")))
outputs_root <- if (!is.null(cfg$outputs_root)) cfg$outputs_root else file.path(repo, "outputs")
run_dir <- full_run_dir(repo, outputs_root, opt("run"))
MIN_N <- as.integer(opt("min-n", "30"))
POLITICIZED <- strsplit(opt("politicized", paste(c("law_regulation", "data_centers", "labor_automation", "economy_capitalism",
                                                   "privacy_surveillance", "military_security"), collapse = ",")), ",")[[1]]
out <- file.path(outputs_root, "spillover")
dir.create(out, recursive = TRUE, showWarnings = FALSE)
started <- Sys.time()

fr <- load_full_run(run_dir, repo, opt("subreddits", file.path(repo, "config", "subreddits.csv")))
cb <- fr$codebook
topic_codes <- cb$code[cb$field == "topic"]
topic_label <- setNames(cb$label[cb$field == "topic"], topic_codes)
bad <- setdiff(c(POLITICIZED, "national_politics"), topic_codes)
if (length(bad)) stop("Not topics of the codebook: ", paste(bad, collapse = ", "))

POL <- "Political subreddits"; NONPOL <- "Non-political subreddits"
NONPOL_BROAD <- c("Tech", "State and local", "Environment", "Work and creative", "AskReddit")
SPACE_ORDER <- c(POL, NONPOL, NONPOL_BROAD, "AI communities")
x <- fr$texts |> filter(in_frame) |>
  mutate(ai = valid %in% TRUE & relevant %in% TRUE,
         space = case_when(broad == "Politics" ~ POL, TRUE ~ broad),
         pooled = case_when(broad == "Politics" ~ POL, broad %in% NONPOL_BROAD ~ NONPOL, TRUE ~ NA_character_))
ind <- indicator_cols(x$topics, unique(c(POLITICIZED, "national_politics")), "t_")
x <- bind_cols(x, ind) |>
  mutate(politicized = as.numeric(rowSums(across(all_of(paste0("t_", POLITICIZED)))) > 0),
         national_politics = t_national_politics,
         either = as.numeric(politicized == 1 | national_politics == 1), non_political = 1 - either)
for (v in c("politicized", "national_politics", "either", "non_political", paste0("t_", POLITICIZED))) x[[v]][!x$ai] <- NA
ys <- c("politicized", "national_politics", "either", "non_political", paste0("t_", POLITICIZED))
MEASURE_LAB <- c(politicized = "Politicized (any of the policy topics)", national_politics = "National politics",
                 either = "Any of the above", non_political = "None of the above (other texts about AI)")
measure_label <- function(m) ifelse(m %in% names(MEASURE_LAB), MEASURE_LAB[m], unname(topic_label[sub("^t_", "", m)]))
cat(sprintf("%s texts about AI in the frame; estimating\n", format(sum(x$ai), big.mark = ",")))

# --------------------------------------------------------------------------- shares

sh <- bind_rows(
  west(x, ys, by = c("space", "period"), domain = x$ai),
  west(x |> mutate(space = pooled), ys, by = c("space", "period"), domain = x$ai & x$pooled %in% NONPOL)) |>
  filter(!is.na(space), n > 0) |>
  mutate(space = factor(space, SPACE_ORDER), period = factor(period, PERIOD_ORDER), measure_label = measure_label(measure)) |>
  arrange(space, measure, period) |> distinct(space, period, measure, .keep_all = TRUE)
write_csv(sh |> select(space, period, measure, measure_label, est, se, lo, hi, n), file.path(out, "shares.csv"), na = "")

chg <- function(from) {
  a <- filter(sh, period == from); b <- filter(sh, period == "2026 (Jan-Oct)")
  inner_join(a, b, by = c("space", "measure", "measure_label"), suffix = c("_from", "_to")) |>
    transmute(space, measure, measure_label, from = from, to = "2026 (Jan-Oct)", share_from = est_from, share_to = est_to,
              change = est_to - est_from, se = sqrt(se_from^2 + se_to^2), lo = change - 1.96 * se, hi = change + 1.96 * se,
              n_from, n_to)
}
changes <- bind_rows(chg("Dec 2022-2023"), chg("2024"), chg("2025")) |>
  arrange(space, measure, factor(from, PERIOD_ORDER))
write_csv(changes, file.path(out, "changes.csv"), na = "")

# --------------------------------------------------------------------------- volume (weighted totals)

wtot1 <- function(y, w, stratum) {
  inf <- !is.na(w)
  z <- ifelse(is.na(y), 0, y)[inf] * w[inf]; s <- stratum[inf]
  zbar <- ave(z, s, FUN = mean)
  ss <- tapply((z - zbar)^2, s, sum); nh <- tapply(z, s, length)
  se <- sqrt(sum(ifelse(nh > 1, nh / (nh - 1) * ss, 0)))
  c(est = sum(z), se = se, lo = sum(z) - 1.96 * se, hi = sum(z) + 1.96 * se)
}
vol_rows <- list()
for (sp in c(SPACE_ORDER)) for (pe in PERIOD_ORDER) {
  in_g <- (if (sp == NONPOL) x$pooled %in% NONPOL else x$space %in% sp) & x$period == pe
  if (!any(in_g & x$ai)) next
  for (m in c("ai", "politicized", "national_politics")) {
    y <- as.numeric(x[[m]]); y[!(in_g & x$ai)] <- 0
    e <- wtot1(y, x$w, x$stratum)
    vol_rows[[length(vol_rows) + 1]] <- tibble(space = sp, period = pe,
                                               measure = c(ai = "texts about AI", politicized = "politicized",
                                                           national_politics = "national politics")[[m]],
                                               est = e[["est"]], se = e[["se"]], lo = e[["lo"]], hi = e[["hi"]],
                                               n = sum(in_g & x$ai & y > 0))
  }
}
vol <- bind_rows(vol_rows) |> mutate(across(c(est, se, lo, hi), ~ round(.x)))
write_csv(vol, file.path(out, "volume.csv"), na = "")

# --------------------------------------------------------------------------- location: where political talk about AI happens

xl <- x |> filter(pooled %in% c(POL, NONPOL)) |> mutate(outside = as.numeric(pooled == NONPOL))
loc_rows <- list()
LOC_LAB <- c(ai = "all texts about AI", non_political = "non-political texts about AI (baseline)",
             politicized = "politicized", national_politics = "national politics")
for (m in names(LOC_LAB)) {
  dom <- xl$ai & (if (m == "ai") TRUE else xl[[m]] %in% 1)
  e <- west(xl, "outside", by = "period", domain = dom)
  loc_rows[[m]] <- e |> mutate(measure = LOC_LAB[[m]])
}
loc <- bind_rows(loc_rows) |> filter(n > 0) |> mutate(period = factor(period, PERIOD_ORDER)) |>
  select(period, measure, share_in_non_political = est, se, lo, hi, n) |> arrange(measure, period)
write_csv(loc, file.path(out, "location.csv"), na = "")

# --------------------------------------------------------------------------- figures

th <- theme_minimal(base_size = 9) +
  theme(panel.grid = element_blank(), plot.title.position = "plot", plot.caption.position = "plot",
        plot.title = element_text(size = 10.5, face = "bold"), plot.subtitle = element_text(size = 8, colour = "grey30"),
        plot.caption = element_text(size = 7, colour = "grey40", hjust = 0), legend.position = "bottom",
        axis.line = element_line(colour = "black", linewidth = 0.3), axis.ticks = element_line(colour = "black", linewidth = 0.3),
        axis.text = element_text(size = 7.5, colour = "grey15"), strip.text = element_text(size = 8.5, hjust = 0, face = "bold"),
        plot.margin = margin(6, 14, 6, 6))
pct <- scales::label_percent(accuracy = 1)
PERIOD_LAB <- c(`before ChatGPT` = "before\nChatGPT", `Dec 2022-2023` = "Dec 2022\n-2023", `2024` = "2024", `2025` = "2025",
                `2026 (Jan-Oct)` = "2026\n(Jan-Oct)")
SPACE_COL <- c(`Political subreddits` = "#1F4E79", `Non-political subreddits` = "#E07B39", Tech = "#4477AA",
               `State and local` = "#117733", Environment = "#44AA99", `Work and creative` = "#DDAA33", AskReddit = "#888888")
src <- sprintf("Coded by %s (LLM classification, codebook v2). Weighted to the population of texts about AI; 95%% intervals.",
               fr$info$model %||% "an LLM")
cap <- function(extra, width = 150) paste(strwrap(paste(extra, src), width), collapse = "\n")
# periods as numbers, each line nudged by a fixed offset (dodging misplaces bars when a line skips a period)
px <- function(period, offset = 0) match(as.character(period), PERIOD_ORDER) + offset
x_per <- scale_x_continuous(breaks = seq_along(PERIOD_ORDER), labels = unname(PERIOD_LAB[PERIOD_ORDER]),
                            expand = expansion(add = 0.4))

d1 <- sh |> filter(measure %in% c("politicized", "national_politics"), space != "AI communities", n >= MIN_N) |>
  mutate(lo = pmax(lo, 0), hi = pmin(hi, 1),                     # intervals drawn within 0-100%
         main = space %in% c(POL, NONPOL),
         xx = px(period, ifelse(space == POL, -0.06, ifelse(space == NONPOL, 0.06, 0))),
         panel = factor(ifelse(measure == "politicized", "Politicized (policy topics, no politicians)",
                               "Overtly political (politicians, parties, elections)"),
                        c("Politicized (policy topics, no politicians)", "Overtly political (politicians, parties, elections)")))
p1 <- ggplot(d1, aes(xx, est, colour = space, group = space)) +
  geom_line(data = filter(d1, !main), linewidth = 0.4, alpha = 0.7) +
  geom_line(data = filter(d1, main), linewidth = 1) +
  geom_errorbar(data = filter(d1, main), aes(ymin = lo, ymax = hi), width = 0.15, linewidth = 0.4) +
  geom_point(data = filter(d1, main), size = 1.6) +
  facet_wrap(~panel, ncol = 2, scales = "free_y") +
  scale_colour_manual(values = SPACE_COL, breaks = intersect(names(SPACE_COL), d1$space), name = NULL) + x_per +
  scale_y_continuous(labels = pct, limits = c(0, NA), expand = expansion(mult = c(0, 0.05))) +
  guides(colour = guide_legend(nrow = 1)) +
  labs(title = "Political talk about AI, by where it happens",
       subtitle = "Share of texts about AI with each kind of topic (thick: political vs pooled non-political subreddits; thin: each non-political category)",
       x = NULL, y = "Share of texts about AI",
       caption = cap(sprintf("Politicized: at least one of %s. Estimates on fewer than %d texts left out.",
                             paste(unname(topic_label[POLITICIZED]), collapse = ", "), MIN_N))) + th
ggsave(file.path(out, "S1_politicized_share.png"), p1, width = 9, height = 4.4, dpi = 300, bg = "white")

d2 <- loc |> filter(n >= MIN_N, measure != LOC_LAB[["ai"]]) |>
  mutate(lo = pmax(lo, 0), hi = pmin(hi, 1),
         xx = px(period, c(`non-political texts about AI (baseline)` = 0, politicized = -0.08, `national politics` = 0.08)[measure]))
S2_LAB <- c(`national politics` = "About national politics (politicians, parties, elections)",
            politicized = "On politicized topics (policy, without politicians)",
            `non-political texts about AI (baseline)` = "Neither: other texts about AI (the baseline)")
d2 <- d2 |> mutate(kind = factor(S2_LAB[measure], S2_LAB))
p2 <- ggplot(d2, aes(xx, share_in_non_political, colour = kind, group = kind)) +
  geom_line(linewidth = 0.9) + geom_errorbar(aes(ymin = lo, ymax = hi), width = 0.12, linewidth = 0.4) +
  geom_point(size = 1.6) +
  scale_colour_manual(values = setNames(c("#1F4E79", "#E07B39", "#888888"), S2_LAB), name = "Texts about AI:") + x_per +
  scale_y_continuous(labels = pct, limits = c(0, 1), expand = c(0, 0)) +
  guides(colour = guide_legend(ncol = 1, title.position = "top")) +
  labs(title = "Where political talk about AI happens",
       subtitle = paste0("For each kind of text about AI, the % found in non-political subreddits; the rest is in political\n",
                         "subreddits. Each line is its own 100%."),
       x = NULL, y = "% of that kind of text in\nnon-political subreddits",
       caption = cap(paste("Non-political subreddits hold most talk about AI (grey). A line below grey: that kind of talk is",
                           "concentrated in political subreddits; rising toward grey: it is spreading out of them. AI communities",
                           "left out."), width = 110)) + th +
  theme(legend.title = element_text(size = 8, face = "bold"), legend.justification = "left")
ggsave(file.path(out, "S2_location.png"), p2, width = 6.8, height = 5, dpi = 300, bg = "white")

TOPIC_ROWS <- c("National politics", unname(topic_label[POLITICIZED]))
SUM_ROWS <- c("Any of the above", "None of the above (other texts about AI)")
d3 <- sh |> filter(measure %in% c(paste0("t_", POLITICIZED), "national_politics", "either", "non_political"),
                   space %in% c(POL, NONPOL_BROAD)) |>
  mutate(topic = factor(measure_label, rev(c(TOPIC_ROWS, SUM_ROWS))), summary = measure_label %in% SUM_ROWS,
         .fill = ifelse(n >= MIN_N & !summary, est, NA_real_),
         .lab = ifelse(n >= MIN_N, sprintf("%.2f", 100 * est), ""),
         space = factor(space, c(POL, NONPOL_BROAD)))
p3 <- ggplot(d3, aes(period, topic)) +
  geom_tile(data = filter(d3, !summary), aes(fill = .fill), colour = "white", linewidth = 0.4) +
  geom_tile(data = filter(d3, summary), fill = "grey97", colour = "white", linewidth = 0.4) +
  geom_text(data = filter(d3, !summary), aes(label = .lab, colour = .fill > 0.6 * max(.fill, na.rm = TRUE)), size = 1.9,
            show.legend = FALSE) +
  geom_text(data = filter(d3, summary), aes(label = .lab), size = 1.9, fontface = "bold", colour = "grey15") +
  geom_hline(yintercept = length(SUM_ROWS) + 0.5, colour = "grey30", linewidth = 0.5) +
  facet_wrap(~space, ncol = 3) +
  scale_colour_manual(values = c(`TRUE` = "white", `FALSE` = "grey15"), na.value = "grey15") +
  scale_fill_gradient(low = "#F3F6FA", high = "#1F4E79", na.value = "grey92", labels = pct, limits = c(0, NA),
                      name = "Share of texts about AI (topic rows)",
                      guide = guide_colourbar(title.position = "top", barwidth = unit(6, "cm"), barheight = unit(0.25, "cm"))) +
  scale_y_discrete(limits = rev(c(TOPIC_ROWS, SUM_ROWS))) +
  scale_x_discrete(labels = function(v) ifelse(v %in% names(PERIOD_LAB), PERIOD_LAB[v], v)) +
  labs(title = "Political topics of texts about AI, by space and period",
       subtitle = paste0("% of texts about AI with each topic. A text can have several topics, so the topic rows overlap;\n",
                         "below the line, texts with any of them and texts with none add up to 100%."), x = NULL, y = NULL,
       caption = cap(sprintf("Grey cells: fewer than %d texts.", MIN_N))) + th +
  theme(axis.line = element_blank(), axis.ticks = element_blank(), axis.text.x = element_text(size = 6.5, lineheight = 0.9),
        legend.title = element_text(size = 7.5))
ggsave(file.path(out, "S3_topics_by_space.png"), p3, width = 10, height = 7, dpi = 300, bg = "white")

jsonlite::write_json(list(started = format(started), finished = format(Sys.time()), run = run_dir, politicized = POLITICIZED,
                          min_n = MIN_N, texts_about_ai = sum(x$ai)), file.path(out, "run_info.json"), auto_unbox = TRUE, pretty = TRUE)

# --------------------------------------------------------------------------- console summary
FROM_LAB <- c(`Dec 2022-2023` = "2023", `2024` = "2024", `2025` = "2025")
s <- changes |> filter(measure %in% c("politicized", "national_politics"), space %in% c(POL, NONPOL)) |>
  arrange(space, measure, factor(from, PERIOD_ORDER))
for (i in seq_len(nrow(s)))
  cat(sprintf("%-26s %-18s %s %4.1f%% -> 2026 %4.1f%%  (change %+5.1f points, 95%% CI %+.1f to %+.1f)\n", s$space[i],
              s$measure[i], FROM_LAB[[s$from[i]]], 100 * s$share_from[i], 100 * s$share_to[i], 100 * s$change[i],
              100 * s$lo[i], 100 * s$hi[i]))
l <- loc |> filter(period %in% c("Dec 2022-2023", "2024", "2025", "2026 (Jan-Oct)"))
for (i in seq_len(nrow(l)))
  cat(sprintf("In non-political subreddits: %-40s %-15s %4.1f%%  (95%% CI %.1f to %.1f; n %s)\n", l$measure[i], l$period[i],
              100 * l$share_in_non_political[i], 100 * l$lo[i], 100 * l$hi[i], format(l$n[i], big.mark = ",")))
cat("Done:", out, "\n")
