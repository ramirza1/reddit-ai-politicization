# 25_results.R: weighted results of the full classification run (23): topics, valence and arousal, discrete emotions,
# Provenance: COMM_5500_Project-Analysis scripts/09_results.R (commit cfa247e), brought here on 11 Dec 2026. Unchanged apart from
# paths (one working folder, work_root, in place of source_root), script numbers and file names.
# and topics by affect, as tables and figures (analysis plan, 6 Dec).
#
#   Rscript scripts/25_results.R                  # the run in config/full_run.yaml
#   Rscript scripts/25_results.R --run <folder>   # another run folder;  --min-n 30: cells shown in heatmaps
#
# Weighting (scripts/full_run_data.R): one combined design. Focal subreddits' posts and comments are represented by
# their focal cells; the rest of each category, per period, by the category-tier texts from its other subreddits;
# each text weighted by its stratum's N / valid answers, so estimates describe the population of AI texts, not the
# drawn sample. Every estimate uses this one frame (subreddit-level ones: the 17 focal subreddits). "All communities"
# is dominated by the AI communities, which hold most AI texts; "Outside AI communities" is shown beside it. Every
# estimate has a 95% interval (strata of the combined design) and its unweighted n.
# Topics, emotions and flags are shares of texts about AI; a text can have several topics, so topic shares add up to
# more than 100% (normalised only in the composition figure). Valence: a text's valence is the mean over its targets,
# averaged over texts; valence toward a target uses the texts that evaluate it. Arousal is per text.
#
# Writes <outputs_root>/figures/R*.png, <outputs_root>/tables/*.csv and <outputs_root>/results_index.md (what each one
# shows), short paths because Windows cuts file names past 260 characters. Heatmap cells with fewer than --min-n texts
# are left grey and unlabelled. --subreddits: the subreddit config (series starts; default config/subreddits.csv).
#
# Packages: install.packages(c("arrow", "dplyr", "tidyr", "readr", "yaml", "jsonlite", "ggplot2", "scales")); "ggrepel"
# (optional) keeps scatterplot labels apart

suppressPackageStartupMessages({ library(dplyr); library(tidyr); library(readr); library(ggplot2) })
args <- commandArgs(trailingOnly = TRUE)
opt <- function(name, default = NULL) { i <- which(args == paste0("--", name)); if (length(i)) args[i + 1] else default }
here <- local({ f <- sub("--file=", "", grep("--file=", commandArgs(FALSE), value = TRUE))
                if (length(f)) dirname(f[1]) else if (file.exists("scripts/helpers.R")) "scripts" else "." })
source(file.path(here, "helpers.R")); source(file.path(here, "full_run_data.R"))
repo <- find_repo("25_results.R")
cfg <- yaml::read_yaml(opt("config", file.path(repo, "config", "paths.yaml")))
outputs_root <- if (!is.null(cfg$outputs_root)) cfg$outputs_root else file.path(repo, "outputs")
run_dir <- full_run_dir(repo, outputs_root, opt("run"))
MIN_N <- as.integer(opt("min-n", "30"))
out <- outputs_root
dir.create(file.path(out, "tables"), recursive = TRUE, showWarnings = FALSE)
dir.create(file.path(out, "figures"), recursive = TRUE, showWarnings = FALSE)
t0 <- Sys.time()
fr <- load_full_run(run_dir, repo, opt("subreddits", file.path(repo, "config", "subreddits.csv")))
cb_version <- sub("^codebook_(.*)\\.csv$", "\\1", basename(fr$info$codebook %||% "codebook_v2.csv"))
SRC_NOTE <- sprintf(" Coded by %s (LLM classification, codebook %s).", fr$info$model %||% "an LLM", cb_version)
cb <- fr$codebook
cat(sprintf("%s texts; weighting and estimating\n", format(nrow(fr$texts), big.mark = ",")))

# --------------------------------------------------------------------------- labels, colours, theme

topic_codes <- cb$code[cb$field == "topic"]; topic_label <- setNames(cb$label[cb$field == "topic"], topic_codes)
topic_group <- setNames(cb$group[cb$field == "topic"], topic_codes)
target_codes <- cb$code[cb$field == "target"]
TARGET_SHORT <- c(ai_technology = "AI technology", ai_products = "AI products", ai_companies = "AI companies",
                  businesses_non_ai = "Businesses (not AI)", government = "Government", foreign_countries = "Foreign countries",
                  data_centers = "Data centers", economic_system = "Economic system", pro_ai_people = "Pro-AI people",
                  anti_ai_people = "Anti-AI people", artists_creators = "Artists and creators", reddit_users = "Reddit users",
                  self = "The writer", other = "Other")
target_label <- function(x) ifelse(x %in% names(TARGET_SHORT), TARGET_SHORT[x], x)
emotion_codes <- intersect(EMOTION_ORDER, cb$code[cb$field == "emotion"])
EMO_LABEL <- setNames(tools::toTitleCase(emotion_codes), emotion_codes)
# Colours follow the descriptive figures (07_figures.R): case studies as FORUM_COLS; topic groups as the
# matching community categories (work: yellow, as "Work and creative"; politics: navy; the AI industry: wine); heatmaps
# in the same navy ramp. Valence: red below 0, blue above, grey between.
CASE_COL <- c(antiai = "#882255", accelerate = "#DDAA33", technology = "#4477AA")
SCOPE_COL <- c(`All communities` = "#1F4E79", `Outside AI communities` = "#E07B39")
GROUP_COL <- c(`Work and the economy` = "#DDAA33", `Using AI` = "#CC6677", `AI content and creativity` = "#E07B39",
               `The AI industry and technology` = "#882255", `Politics, law and society` = "#1F4E79")
TOPIC_COL <- c(labor_automation = "#DDAA33", job_hunt = "#A8801A", economy_capitalism = "#7A5C12", education = "#EBCB6B",
               working_with_ai = "#CC6677", coding_with_ai = "#E8A0B4", companion_chatbots = "#9E3D52",
               ai_images_slop = "#E07B39", ai_art = "#A9501C", creative_media = "#F2B27F", ai_social_media = "#6E3510",
               ai_capabilities = "#882255", ai_companies_models = "#C060A8", agi = "#4F1030", humans_vs_machines = "#D79CC8",
               ai_consciousness = "#6B4C9A",
               national_politics = "#1F4E79", pro_anti_debate = "#4477AA", law_regulation = "#88CCEE", data_centers = "#44AA99",
               privacy_surveillance = "#2E6F95", health_medicine = "#117733", military_security = "#333F66",
               disability_accessibility = "#6699CC", clanker_slurs = "#555555")
NEG <- "#B2182B"; POS <- "#2166AC"; MID <- "#9A9A9A"; ARO <- "#333333"; HEAT_LO <- "#F3F6FA"; HEAT_HI <- "#1F4E79"
BANDS <- c("very negative", "negative", "neutral", "positive", "very positive")
BAND_COL <- setNames(c("#B2182B", "#EF8A62", "#D9D9D9", "#67A9CF", "#2166AC"), BANDS)
BAND_KEY <- setNames(paste0(BANDS, "\n(", c("-1 to -0.6", "-0.6 to -0.2", "-0.2 to 0.2", "0.2 to 0.6", "0.6 to 1"), ")"), BANDS)
th <- theme_minimal(base_size = 9) +
  theme(panel.grid = element_blank(), plot.title.position = "plot", plot.caption.position = "plot",
        plot.title = element_text(size = 10.5, face = "bold"), plot.subtitle = element_text(size = 8, colour = "grey30"),
        plot.caption = element_text(size = 7, colour = "grey40", hjust = 0), legend.position = "bottom",
        axis.line = element_line(colour = "black", linewidth = 0.3), axis.ticks = element_line(colour = "black", linewidth = 0.3),
        axis.text = element_text(size = 7.5, colour = "grey15"), strip.text = element_text(size = 8.5, hjust = 0, face = "bold"),
        plot.margin = margin(6, 14, 6, 6))
pct <- scales::label_percent(accuracy = 1)
rev_f <- function(v) { v <- as.factor(v); factor(v, rev(levels(v))) }
PERIOD_LAB <- c(`before ChatGPT` = "before\nChatGPT", `Dec 2022-2023` = "Dec 2022\n-2023", `2024` = "2024", `2025` = "2025",
                `2026 (Jan-Oct)` = "2026\n(Jan-Oct)")
x_periods <- function(...) scale_x_discrete(labels = function(v) ifelse(v %in% names(PERIOD_LAB), PERIOD_LAB[v], v), ...)
sign_col <- function(lo, hi) ifelse(hi < 0, "below 0", ifelse(lo > 0, "above 0", "interval spans 0"))
SIGN_COL <- c(`below 0` = NEG, `interval spans 0` = MID, `above 0` = POS)
ceil_to <- function(v, step) step * ceiling(max(v, na.rm = TRUE) / step - 1e-9)
CI_NOTE <- "Weighted to the population of AI texts; bars show 95% confidence intervals."
PT_NOTE <- "Weighted to the population of AI texts; point estimates (intervals in the tables)."
registry <- list()
reg <- function(file, what) registry[[length(registry) + 1]] <<- c(file = file, what = what)
save_tbl <- function(d, name, what) { write_csv(d, file.path(out, "tables", paste0(name, ".csv")), na = ""); reg(paste0("tables/", name, ".csv"), what) }
save_fig <- function(p, name, w, h, what) {
  name <- paste0("R", name)                                         # R: results (F*: the descriptive figures)
  ggsave(file.path(out, "figures", paste0(name, ".png")), p, width = w, height = h, dpi = 300, bg = "white")
  reg(paste0("figures/", name, ".png"), what)
}
dp <- function(k) function(v) sprintf(paste0("%.", k, "f"), 100 * v)      # heatmap labels: percent, k decimals
heat <- function(d, x, y, title, subtitle, caption, signed = FALSE, value = "est", label_fun = dp(0),
                 legend = "Share of texts about AI", label_size = 2.4) {
  d <- d |> mutate(.show = n >= MIN_N, .fill = ifelse(.show, .data[[value]], NA_real_),
                   .lab = ifelse(.show, label_fun(.data[[value]]), ""))
  p <- ggplot(d, aes(.data[[x]], .data[[y]], fill = .fill)) + geom_tile(colour = "white", linewidth = 0.4) +
    geom_text(aes(label = .lab, colour = abs(.fill) > (if (signed) 0.45 else 0.6 * max(abs(.fill), na.rm = TRUE))), size = label_size,
              show.legend = FALSE) +
    scale_colour_manual(values = c(`TRUE` = "white", `FALSE` = "grey15"), na.value = "grey15") +
    labs(title = title, subtitle = subtitle, caption = caption, x = NULL, y = NULL) + th +
    theme(axis.line = element_blank(), axis.ticks = element_blank(), axis.text.x = element_text(angle = 30, hjust = 1),
          legend.title = element_text(size = 7.5), legend.text = element_text(size = 7))
  if (x == "period") p <- p + x_periods() + theme(axis.text.x = element_text(angle = 0, hjust = 0.5, lineheight = 0.9))
  bar <- guide_colourbar(title.position = "top", barwidth = unit(6, "cm"), barheight = unit(0.25, "cm"))
  if (signed) p + scale_fill_gradient2(low = NEG, mid = "#F7F7F7", high = POS, midpoint = 0, limits = c(-1, 1),
                                       na.value = "grey92", name = "Mean valence", guide = bar)
  else p + scale_fill_gradient(low = HEAT_LO, high = HEAT_HI, na.value = "grey92", labels = pct, name = legend,
                               limits = c(0, NA), n.breaks = 5, guide = bar)
}
mid_stack <- function(d, bar, seg, value)                         # centre of each segment, first level on the left
  d |> arrange(.data[[bar]], .data[[seg]]) |> group_by(.data[[bar]]) |>
    mutate(.mid = cumsum(.data[[value]]) - .data[[value]] / 2) |> ungroup()
spread_labels <- function(y, gap) {                                # end-of-line labels at least `gap` apart, order kept
  o <- order(y); s <- y[o]
  for (i in seq_along(s)[-1]) s[i] <- max(s[i], s[i - 1] + gap)
  s <- s - (mean(s) - mean(y[o])) * 0.5                            # recentre part-way so the stack doesn't drift up
  for (i in seq_along(s)[-1]) s[i] <- max(s[i], s[i - 1] + gap)
  out <- y; out[o] <- s; out
}
end_lines <- function(d, title, file, w, h, what, caption, subtitle = NULL) {   # topic shares over periods, labelled at the end
  d <- d |> mutate(period = droplevels(factor(period, PERIOD_ORDER)))        # positions = the periods shown
  last <- d |> group_by(topic_label) |> filter(as.integer(period) == max(as.integer(period))) |> ungroup()
  top <- max(d$est) * 1.08
  last$ly <- spread_labels(last$est, gap = top * 0.045)
  nper <- nlevels(droplevels(d$period))
  p <- ggplot(d, aes(period, est, group = topic_label, colour = topic)) +
    geom_line(linewidth = 0.7) + geom_point(size = 1.4) +
    geom_segment(data = last, aes(x = as.integer(period) + 0.05, xend = as.integer(period) + 0.22, y = est, yend = ly),
                 linewidth = 0.25) +
    geom_text(data = last, aes(x = as.integer(period) + 0.25, y = ly, label = topic_label), hjust = 0, size = 2.6) +
    x_periods(expand = expansion(add = c(0.3, 0.6 + 0.35 * nper))) +
    scale_y_continuous(labels = pct, expand = c(0, 0)) +
    scale_colour_manual(values = TOPIC_COL, guide = "none") + coord_cartesian(ylim = c(0, top), clip = "off") +
    labs(title = title, subtitle = subtitle, x = NULL, y = "Share of texts about AI", caption = caption) + th
  save_fig(p, file, w, h, what)
}

# --------------------------------------------------------------------------- analysis frames

x <- fr$texts |> mutate(ai = valid %in% TRUE & relevant %in% TRUE)
ind_t <- indicator_cols(x$topics, topic_codes, "t_"); ind_t[!x$ai, ] <- NA
ind_e <- as_tibble(sapply(emotion_codes, function(e) ifelse(x$ai, as.numeric(x$emotion %in% e), NA))); names(ind_e) <- paste0("e_", emotion_codes)
ind_et <- indicator_cols(x$emotion_targets, target_codes, "et_"); ind_et[!x$ai, ] <- NA
tv <- fr$targets |> group_by(id, target) |> summarise(v = mean(valence, na.rm = TRUE), .groups = "drop") |>
  pivot_wider(names_from = target, values_from = v, names_prefix = "v_")
for (tc in target_codes) if (!paste0("v_", tc) %in% names(tv)) tv[[paste0("v_", tc)]] <- NA_real_
x <- bind_cols(x, ind_t, ind_e, ind_et) |> left_join(tv, by = "id")
for (tc in target_codes) x[[paste0("has_", tc)]] <- ifelse(x$ai, as.numeric(!is.na(x[[paste0("v_", tc)]])), NA)
band_of <- function(v) as.character(cut(v, c(-Inf, -0.6, -0.2, 0.2, 0.6, Inf), labels = BANDS, right = FALSE))
x$band_ai <- band_of(x$valence_ai_technology)
for (b in BANDS) x[[paste0("b_", gsub(" ", "_", b))]] <- ifelse(is.na(x$band_ai), NA, as.numeric(x$band_ai == b))
x$outside_ai <- ifelse(x$category == "AI communities", "AI communities", "Outside AI communities")
focal_subs <- unique(x$subreddit[x$tier == "focal"])
x$focal_sub <- ifelse(x$subreddit %in% focal_subs, x$subreddit, NA_character_)
fx <- filter(x, in_frame)                                         # the combined design's frame
cat_t <- fx; foc <- fx
ai_c <- cat_t$ai; ai_f <- foc$ai & !is.na(foc$focal_sub)
n_cat <- sum(ai_c); n_foc <- sum(ai_f)
lab_topics <- function(d) d |> mutate(topic = sub("^t_", "", measure), topic_label = unname(topic_label[topic]),
                                      topic_group = unname(topic_group[topic]))
scoped <- function(ys, by = character(), domain_extra = TRUE) {   # all communities, and outside AI communities
  a <- west(cat_t, ys, by, domain = ai_c & domain_extra) |> mutate(scope = "All communities")
  o <- west(cat_t, ys, by, domain = ai_c & domain_extra & cat_t$category != "AI communities") |> mutate(scope = "Outside AI communities")
  bind_rows(a, o)
}
order_periods <- function(d) d |> mutate(period = factor(period, PERIOD_ORDER))
y26 <- cat_t$period == "2026 (Jan-Oct)"
wrap_cap <- function(s, width = 150) paste(strwrap(s, width), collapse = "\n")
cap_cat <- function(extra = "", ci = TRUE, width = 150)
  wrap_cap(paste0(if (ci) CI_NOTE else PT_NOTE, " Sample: ", format(n_cat, big.mark = ","), " texts about AI.", extra, SRC_NOTE), width)
cap_foc <- function(extra = "", ci = TRUE, width = 150)
  wrap_cap(paste0(if (ci) CI_NOTE else PT_NOTE, " Sample (focal subreddits): ", format(n_foc, big.mark = ","), " texts about AI.", extra, SRC_NOTE), width)
grey_note <- sprintf(" Grey: fewer than %d texts.", MIN_N)

# --------------------------------------------------------------------------- 1. topics

tcols <- paste0("t_", topic_codes)
t_all <- scoped(tcols) |> lab_topics()
save_tbl(t_all |> select(scope, topic, topic_label, topic_group, est, se, lo, hi, n), "topics_overall",
         "Share of texts about AI with each topic, all communities and outside AI communities")
ord <- t_all |> filter(scope == "All communities") |> arrange(est) |> pull(topic_label)
topics_dots <- function(d, title, file, h, what) {
  p <- ggplot(d |> mutate(topic_label = factor(topic_label, intersect(ord, topic_label))), aes(est, topic_label, colour = scope)) +
    geom_errorbar(aes(xmin = lo, xmax = hi), orientation = "y", width = 0.3, linewidth = 0.4, position = position_dodge(width = 0.6)) +
    geom_point(size = 1.6, position = position_dodge(width = 0.6)) +
    scale_colour_manual(values = SCOPE_COL, name = NULL) +
    scale_x_continuous(labels = pct, limits = c(0, ceil_to(d$hi, 0.05)), expand = c(0, 0)) +
    labs(title = title, subtitle = "Share of texts about AI with each topic (topics from LLM classification; a text can have several)",
         x = "Share of texts about AI", y = NULL, caption = cap_cat(width = 120)) + th
  save_fig(p, file, 7.2, h, what)
}
topics_dots(t_all, "Topics of texts about AI", "01_topics_overall", 6, "Topic prevalence, all communities vs outside AI communities")
topics_dots(filter(t_all, topic_label %in% tail(ord, 10)), "The ten most common topics of texts about AI", "01b_topics_top10", 3.8,
            "Topic prevalence, ten most common topics, all communities vs outside AI communities")

t_per <- scoped(tcols, "period") |> lab_topics() |> order_periods()
save_tbl(t_per |> select(scope, period, topic, topic_label, topic_group, est, se, lo, hi, n) |> arrange(scope, topic, period),
         "topics_by_period", "Topic prevalence by period, all communities and outside AI communities")
p <- heat(filter(t_per, scope == "All communities") |> mutate(topic_label = factor(topic_label, ord)), "period", "topic_label",
          "Topics of texts about AI by period, all communities", "Share of texts about AI with each topic (%; topics from LLM classification)",
          cap_cat(grey_note, ci = FALSE, width = 110), label_fun = dp(2), label_size = 2.3)
save_fig(p, "02_topics_by_period_heatmap", 6.2, 7, "Topic x period heatmap, all communities")
top8 <- head(rev(ord), 8)
end_lines(filter(t_per, scope == "All communities", topic_label %in% top8), "The eight most common topics over time, all communities",
          subtitle = "Share of texts about AI with each topic (topics from LLM classification)",
          "03_topics_by_period_lines", 7.2, 4.4, "Top 8 topics over time, all communities",
          cap_cat(" Colours follow topic groups (yellow: work and the economy; pink: using AI; orange: AI content; wine: the AI industry; blue: politics, law and society).",
                  ci = FALSE, width = 140))

t_br <- west(cat_t, tcols, "broad", domain = ai_c) |> lab_topics() |> mutate(broad = factor(broad, BROAD_ORDER))
save_tbl(t_br |> select(broad, topic, topic_label, topic_group, est, se, lo, hi, n), "topics_by_broad_category", "Topic prevalence by broad category")
p <- heat(t_br |> mutate(topic_label = factor(topic_label, ord)), "broad", "topic_label", "Topics of texts about AI by broad category",
          "Share of texts about AI with each topic (%; topics from LLM classification)", cap_cat(grey_note, ci = FALSE, width = 120), label_fun = dp(2), label_size = 2.1)
save_fig(p, "04_topics_by_broad_category", 7, 7, "Topic x broad category heatmap")
t_ca <- west(cat_t, tcols, "category", domain = ai_c) |> lab_topics() |> mutate(category = factor(category, CATEGORY_ORDER))
save_tbl(t_ca |> select(category, topic, topic_label, topic_group, est, se, lo, hi, n), "topics_by_category", "Topic prevalence by detailed category")
p <- heat(t_ca |> mutate(topic_label = factor(topic_label, ord)), "category", "topic_label", "Topics of texts about AI by category",
          "Share of texts about AI with each topic (%; topics from LLM classification)", cap_cat(grey_note, ci = FALSE, width = 130), label_fun = dp(1), label_size = 2.2)
save_fig(p, "05_topics_by_category", 7.2, 7, "Topic x detailed category heatmap")
t_fo <- west(foc, tcols, "focal_sub", domain = ai_f) |> filter(!is.na(focal_sub)) |> rename(subreddit = focal_sub) |> lab_topics()
sub_ord <- foc |> filter(!is.na(focal_sub)) |> distinct(subreddit, category) |> mutate(category = factor(category, CATEGORY_ORDER)) |> arrange(category, subreddit) |> pull(subreddit)
save_tbl(t_fo |> select(subreddit, topic, topic_label, topic_group, est, se, lo, hi, n), "topics_by_focal_subreddit", "Topic prevalence by focal subreddit")
p <- heat(t_fo |> mutate(topic_label = factor(topic_label, ord), subreddit = factor(paste0("r/", subreddit), paste0("r/", sub_ord))),
          "subreddit", "topic_label", "Topics of texts about AI by focal subreddit", "Share of texts about AI with each topic (%; topics from LLM classification)",
          cap_foc(grey_note, ci = FALSE, width = 130), label_fun = dp(1), label_size = 1.9)
save_fig(p, "06_topics_by_focal_subreddit", 7.2, 7.2, "Topic x focal subreddit heatmap (subreddits ordered by category)")
t_cs <- west(foc, tcols, c("focal_sub", "period"), domain = foc$ai & foc$subreddit %in% CASE_STUDIES) |>
  filter(focal_sub %in% CASE_STUDIES) |> rename(subreddit = focal_sub) |> lab_topics() |> order_periods()
save_tbl(t_cs |> select(subreddit, period, topic, topic_label, est, se, lo, hi, n) |> arrange(subreddit, topic, period),
         "topics_case_studies_by_period", "Topic prevalence by period in r/antiai, r/accelerate and r/technology")
p <- heat(t_cs |> mutate(topic_label = factor(topic_label, ord), subreddit = factor(paste0("r/", subreddit), paste0("r/", CASE_STUDIES))),
          "period", "topic_label", "Topics over time in the three case-study communities", "Share of texts about AI with each topic (%; topics from LLM classification)",
          cap_foc(paste0(grey_note, " Each community from its first period (r/antiai from March 2025, r/accelerate from January 2025)."),
                  ci = FALSE, width = 130), label_fun = dp(1), label_size = 2.1) +
  facet_grid(~ subreddit, scales = "free_x", space = "free_x")
save_fig(p, "07_topics_case_studies", 7.2, 7, "Topic x period heatmaps for r/antiai, r/accelerate, r/technology")
for (i in seq_along(CASE_STUDIES)) {                              # top 5 topics in each community, over time
  s <- CASE_STUDIES[i]
  top5 <- t_fo |> filter(subreddit == s) |> slice_max(est, n = 5, with_ties = FALSE) |> pull(topic)
  end_lines(t_cs |> filter(subreddit == s, topic %in% top5, n >= MIN_N), sprintf("The five most common topics in r/%s over time", s),
            subtitle = "Share of texts about AI with each topic (topics from LLM classification)",
            sprintf("07%s_topics_%s_lines", letters[i + 1], s), 6, 3.8, sprintf("Top 5 topics over time in r/%s", s),
            cap_foc(sprintf(" Five most common topics in r/%s over the whole series; periods with %d+ texts.", s, MIN_N), ci = FALSE, width = 120))
}

frac <- cat_t |> filter(ai) |> select(id, w, broad, all_of(tcols)) |>
  mutate(k = rowSums(across(all_of(tcols)))) |> filter(k > 0) |>
  pivot_longer(all_of(tcols), names_to = "topic", values_to = "has") |> filter(has == 1) |>
  mutate(topic = sub("^t_", "", topic), topic_group = unname(topic_group[topic]), share = w / k)
comp <- bind_rows(frac |> mutate(broad = "All communities"), frac) |> group_by(broad, topic_group) |>
  summarise(s = sum(share), .groups = "drop") |> group_by(broad) |> mutate(share = s / sum(s)) |> ungroup() |>
  mutate(broad = factor(broad, c("All communities", BROAD_ORDER)))
save_tbl(comp |> select(broad, topic_group, share), "topic_group_composition_by_broad",
         "Composition of AI talk by topic group (each text's weight split equally among its topics; adds to 100%)")
comp <- comp |> mutate(topic_group = factor(topic_group, names(GROUP_COL)))
p <- ggplot(comp, aes(share, rev_f(broad), fill = topic_group)) + geom_col(width = 0.7, position = position_stack(reverse = TRUE)) +
  geom_text(data = mid_stack(comp, "broad", "topic_group", "share") |> filter(share >= 0.05),
            aes(x = .mid, label = pct(share), colour = topic_group %in% c("Work and the economy", "Using AI")), size = 2.4, show.legend = FALSE) +
  scale_colour_manual(values = c(`TRUE` = "grey15", `FALSE` = "white"), guide = "none") +
  scale_x_continuous(labels = pct, expand = c(0, 0)) +
  scale_fill_manual(values = GROUP_COL, name = NULL) +
  guides(fill = guide_legend(nrow = 2)) +
  labs(title = "What AI talk is about, by community type", subtitle = "Topic groups (topics from LLM classification), normalised to 100% (multi-topic texts split equally)",
       x = NULL, y = NULL, caption = cap_cat(ci = FALSE)) + th
save_fig(p, "08_topic_groups_by_broad_category", 7.2, 3.8, "Normalised composition by topic group and broad category (stacked)")

newt <- x |> filter(ai, !is.na(proposed_new_topic)) |> mutate(t = tolower(trimws(proposed_new_topic))) |>
  group_by(proposed_new_topic = t) |> summarise(texts = n(), weighted = sum(w, na.rm = TRUE), .groups = "drop") |>
  arrange(desc(texts))
save_tbl(newt, "proposed_new_topics", "Proposed new topics (texts about AI that fit no topic), all of the run, by count")
p <- ggplot(head(newt, 10) |> mutate(proposed_new_topic = factor(proposed_new_topic, rev(proposed_new_topic))), aes(texts, proposed_new_topic)) +
  geom_col(fill = "#BDBDBD", width = 0.7) +
  geom_text(aes(label = scales::comma(texts)), hjust = -0.15, size = 2.5, colour = "grey20") +
  scale_x_continuous(expand = expansion(mult = c(0, 0.12)), labels = scales::comma) +
  labs(title = "Ten most frequent proposed new topics", subtitle = sprintf("Topics the LLM proposed for the %s texts about AI that fit no codebook topic (whole run, unweighted)",
                                                                           format(sum(!is.na(x$proposed_new_topic) & x$ai), big.mark = ",")),
       x = "Texts", y = NULL, caption = wrap_cap(paste0("Counts of texts in the sample.", SRC_NOTE), 110)) + th
save_fig(p, "09_proposed_new_topics", 6, 3.4, "Top 10 proposed new topics")

# --------------------------------------------------------------------------- 2. valence and arousal

va_cols <- c("arousal", "text_valence", "valence_ai_technology")
VA_LABEL <- c(arousal = "Arousal (0-100)", text_valence = "Valence, mean over targets", valence_ai_technology = "Valence toward AI technology",
              valence_ai_companies = "Valence toward AI companies")
va_per <- scoped(va_cols, "period") |> order_periods()
save_tbl(va_per |> select(scope, period, measure, est, se, lo, hi, n), "valence_arousal_by_period", "Arousal and valence by period")
# Fixed axes per measure (facets with free scales get these limits through geom_blank): arousal from 0, valence to 0
va_limits <- function(d, measures, aro = c(0, 50), val = c(-0.5, 0)) {
  a <- d[d$measure_code == "arousal", ]; v <- d[d$measure_code != "arousal", ]     # one valence axis for every valence panel
  a_lim <- c(aro[1], max(aro[2], if (nrow(a)) ceil_to(a$hi, 10) else aro[2]))
  v_lim <- c(min(val[1], if (nrow(v)) -ceil_to(-v$lo, 0.25) else val[1]), max(val[2], if (nrow(v)) ceil_to(v$hi, 0.25) else val[2]))
  bind_rows(lapply(measures, function(m) tibble(measure_code = m, y = if (m == "arousal") a_lim else v_lim))) |>
    mutate(measure = factor(VA_LABEL[measure_code], VA_LABEL))
}
zero_lines <- function(measures) data.frame(measure = factor(VA_LABEL[setdiff(measures, "arousal")], VA_LABEL), y = 0)
va_time <- function(d, colour_col, colours, measures, ncol, title, file, w, h, what, caption, aro, val, col_labels = waiver()) {
  d <- d |> mutate(measure_code = measure, measure = factor(VA_LABEL[measure], VA_LABEL))
  dodge <- position_dodge(0.35)
  p <- ggplot(d, aes(period, est, colour = .data[[colour_col]], group = .data[[colour_col]])) +
    geom_blank(data = va_limits(d, measures, aro, val), aes(x = NULL, y = y, colour = NULL, group = NULL)) +
    geom_hline(data = zero_lines(measures), aes(yintercept = y), colour = "grey55", linewidth = 0.3) +
    geom_line(position = dodge, linewidth = 0.6) +
    geom_errorbar(aes(ymin = lo, ymax = hi), width = 0.25, linewidth = 0.4, position = dodge) +
    geom_point(size = 1.5, position = dodge) +
    facet_wrap(~ measure, scales = "free_y", ncol = ncol) + x_periods() + coord_cartesian(clip = "off") +
    scale_y_continuous(expand = c(0, 0)) + scale_colour_manual(values = colours, labels = col_labels, name = NULL) +
    labs(title = title, x = NULL, y = NULL, caption = caption) + th +
    theme(axis.text.x = element_text(size = 6.5, lineheight = 0.9), panel.spacing = unit(14, "pt"))
  save_fig(p, file, w, h, what)
}
va_time(va_per, "scope", SCOPE_COL, va_cols, 3, "Arousal and valence of texts about AI over time", "10_valence_arousal_by_period",
        8.2, 3.6, "Arousal, mean valence and valence toward AI technology by period", cap_cat(), aro = c(0, 50), val = c(-0.5, 0))

vt <- bind_rows(lapply(target_codes, function(tc) {
  dom <- ai_c & y26 & !is.na(cat_t[[paste0("v_", tc)]])
  v <- west(cat_t, paste0("v_", tc), domain = dom) |> mutate(measure = "valence toward the target")
  a <- west(cat_t, "arousal", domain = dom) |> mutate(measure = "arousal of texts evaluating it")
  s <- west(cat_t, paste0("has_", tc), domain = ai_c & y26) |> mutate(measure = "share of texts about AI evaluating it")
  bind_rows(v, a, s) |> mutate(target = tc)
}))
save_tbl(vt |> mutate(target_label = target_label(target)) |> select(target, target_label, measure, est, se, lo, hi, n),
         "valence_arousal_by_target_2026", "Valence toward each target, arousal of texts evaluating it, and share evaluating it, 2026")
# Valence (-1 to 1, coloured by side of 0) beside arousal (0-100), one row per unit labelled with its n
va_dots <- function(d, label_col, title, subtitle, file, h, what, caption, val_name, aro_name) {
  d <- d |> mutate(colour = ifelse(measure == "v", sign_col(lo, hi), "arousal"),
                   measure = factor(ifelse(measure == "v", val_name, aro_name), c(val_name, aro_name)))
  lims <- tibble(measure = factor(c(val_name, val_name, aro_name, aro_name), c(val_name, aro_name)), x = c(-1, 1, 0, 100),
                 lab = d[[label_col]][1])
  p <- ggplot(d, aes(est, .data[[label_col]], colour = colour)) +
    geom_blank(data = lims, aes(x = x, y = lab, colour = NULL)) +
    geom_vline(data = data.frame(measure = factor(val_name, levels(d$measure)), x = 0), aes(xintercept = x), colour = "grey55", linewidth = 0.3) +
    geom_errorbar(aes(xmin = lo, xmax = hi), orientation = "y", width = 0.35, linewidth = 0.4) + geom_point(size = 1.6) +
    facet_wrap(~ measure, scales = "free_x") + scale_x_continuous(expand = c(0, 0)) +
    scale_colour_manual(values = c(SIGN_COL, arousal = ARO), breaks = names(SIGN_COL), name = "Valence", drop = FALSE) +
    labs(title = title, subtitle = subtitle, x = NULL, y = NULL, caption = caption) + th +
    theme(panel.spacing = unit(16, "pt"))
  save_fig(p, file, 7.2, h, what)
}
vt_ord <- vt |> filter(measure == "valence toward the target") |> arrange(est) |> pull(target)
vt_n <- vt |> filter(measure == "valence toward the target") |> select(target, n_eval = n)
vtp <- vt |> filter(measure != "share of texts about AI evaluating it") |> left_join(vt_n, by = "target") |>
  filter(n_eval >= MIN_N) |>
  mutate(label = sprintf("%s (n = %s)", target_label(target), format(n_eval, big.mark = ",", trim = TRUE)),
         label = factor(label, unique(label[order(match(target, vt_ord))])),
         measure = ifelse(measure == "valence toward the target", "v", "a"))
va_dots(vtp, "label", "Who is evaluated, how, and how heatedly (2026)",
        sprintf("Targets with %d+ texts; n = texts evaluating the target", MIN_N), "11_valence_arousal_by_target_2026", 4.6,
        "Valence toward each target and arousal of texts evaluating it, 2026", cap_cat(" 2026 (Jan-Oct) only.", width = 130),
        "Valence toward the target", "Arousal of texts evaluating it (0-100)")

scatter_va <- function(d, xcol, title, file, what, caption, label_prefix = "", lims) {
  d$side <- sign_col(d[[paste0(xcol, "_lo")]], d[[paste0(xcol, "_hi")]])
  p <- ggplot(d, aes(.data[[xcol]], arousal)) +
    geom_vline(xintercept = 0, colour = "grey55", linewidth = 0.3) +
    geom_errorbar(aes(ymin = arousal_lo, ymax = arousal_hi, colour = side), width = 0.012 * diff(lims$x), linewidth = 0.35) +
    geom_errorbar(aes(xmin = .data[[paste0(xcol, "_lo")]], xmax = .data[[paste0(xcol, "_hi")]], colour = side),
                  width = 0.012 * diff(lims$y), orientation = "y", linewidth = 0.35) +
    geom_point(aes(colour = side), size = 1.8) +
    scale_colour_manual(values = SIGN_COL, name = "Valence") +
    (if (requireNamespace("ggrepel", quietly = TRUE))
       ggrepel::geom_text_repel(aes(label = paste0(label_prefix, unit)), size = 2.5, min.segment.length = 0, seed = 1,
                                max.overlaps = Inf, box.padding = 0.4, point.padding = 0.3, force = 2,
                                segment.colour = "grey60", segment.size = 0.2)
     else geom_text(aes(label = paste0(label_prefix, unit)), size = 2.5, hjust = -0.15, vjust = -0.6)) +
    scale_x_continuous(expand = c(0, 0)) + scale_y_continuous(expand = c(0, 0)) + coord_cartesian(xlim = lims$x, ylim = lims$y, clip = "off") +
    labs(title = title, x = VA_LABEL[xcol], y = "Arousal (0-100)", caption = caption) + th + theme(legend.position = "right", plot.margin = margin(10, 14, 6, 6))
  save_fig(p, file, 7.2, 5.2, what)
}
wide_va <- function(d, unit_col, ys = c("arousal", "text_valence", "valence_ai_technology"), dom) {
  west(d, ys, unit_col, domain = dom) |> rename(unit = all_of(unit_col)) |>
    select(unit, measure, est, lo, hi, n) |>
    pivot_wider(names_from = measure, values_from = c(est, lo, hi, n), names_glue = "{measure}_{.value}") |>
    rename_with(~ sub("_est$", "", .x)) |> mutate(n = arousal_n)
}
ZOOM <- " Axes zoomed to the data and shared by the six scatterplots (arousal does not start at 0)."
levels_va <- list(list("broad", cat_t, ai_c, "broad categories", "12", cap_cat(ZOOM, width = 120), ""),
                  list("category", cat_t, ai_c, "categories", "13", cap_cat(ZOOM, width = 120), ""),
                  list("focal_sub", foc, ai_f, "focal subreddits", "14", cap_foc(ZOOM, width = 120), "r/"))
wides <- lapply(levels_va, function(lv) wide_va(lv[[2]], lv[[1]], dom = lv[[3]]) |> filter(!is.na(unit), n >= MIN_N))
allw <- bind_rows(wides)                                          # one set of axes for all six scatterplots
# Axes zoomed to the data (with room for labels), shared by all six so they compare; valence always shows 0
v_all <- c(allw$text_valence_lo, allw$text_valence_hi, allw$valence_ai_technology_lo, allw$valence_ai_technology_hi)
sc_lims <- list(x = c(min(0, floor((min(v_all, na.rm = TRUE) - 0.05) * 10) / 10), max(0, ceiling((max(v_all, na.rm = TRUE) + 0.05) * 10) / 10)),
                y = c(5 * floor((min(allw$arousal_lo, na.rm = TRUE) - 2) / 5), 5 * ceiling((max(allw$arousal_hi, na.rm = TRUE) + 2) / 5)))
for (k in seq_along(levels_va)) {
  lv <- levels_va[[k]]; w <- wides[[k]]
  save_tbl(w |> rename(!!(if (lv[[1]] == "focal_sub") "subreddit" else lv[[1]]) := unit),
           paste0("valence_arousal_by_", if (lv[[1]] == "focal_sub") "focal_subreddit" else lv[[1]]),
           paste("Mean valence (over targets and toward AI technology) and arousal by", lv[[4]]))
  fn <- if (lv[[1]] == "focal_sub") "subreddit" else lv[[1]]
  scatter_va(w, "text_valence", paste("Valence and arousal by", lv[[4]]), paste0(lv[[5]], "a_valence_arousal_", fn),
             paste("Valence (mean over targets) vs arousal by", lv[[4]]), lv[[6]], lv[[7]], sc_lims)
  scatter_va(w, "valence_ai_technology", paste("Valence toward AI technology and arousal by", lv[[4]]),
             paste0(lv[[5]], "b_valence_ai_technology_arousal_", fn), paste("Valence toward AI technology vs arousal by", lv[[4]]), lv[[6]], lv[[7]],
             sc_lims)
}

va_cs <- west(foc, c("arousal", "text_valence", "valence_ai_technology", "valence_ai_companies"), c("focal_sub", "period"),
              domain = foc$ai & foc$subreddit %in% CASE_STUDIES) |> filter(focal_sub %in% CASE_STUDIES) |> rename(subreddit = focal_sub) |>
  order_periods()
save_tbl(va_cs |> select(subreddit, period, measure, est, se, lo, hi, n) |> arrange(subreddit, measure, period),
         "valence_arousal_case_studies_by_period", "Arousal and valence (overall, toward AI technology, toward AI companies) by period, three case studies")
va_time(va_cs |> filter(n >= MIN_N) |> mutate(subreddit = factor(subreddit, CASE_STUDIES)), "subreddit", CASE_COL,
        c("arousal", "text_valence", "valence_ai_technology", "valence_ai_companies"), 2,
        "Valence and arousal over time in the three case-study communities", "15_valence_arousal_case_studies", 7.2, 5.6,
        "Arousal, valence, valence toward AI technology and AI companies over time, three case studies",
        cap_foc(sprintf(" Periods with %d+ texts.", MIN_N)), aro = c(0, 50), val = c(-1, 0.5), col_labels = function(v) paste0("r/", v))

d26 <- cat_t |> filter(ai, period == "2026 (Jan-Oct)")
hist_w <- function(v, w, breaks) { h <- tapply(w, cut(v, breaks, include.lowest = TRUE), sum); h[is.na(h)] <- 0
                                    tibble(bin = names(h), share = as.numeric(h) / sum(w[!is.na(v)])) }
hv <- hist_w(d26$valence_ai_technology, d26$w, seq(-1, 1, 0.1)) |> mutate(mid = seq(-0.95, 0.95, 0.1), measure = VA_LABEL["valence_ai_technology"])
ha <- hist_w(d26$arousal, d26$w, seq(0, 100, 5)) |> mutate(mid = seq(2.5, 97.5, 5), measure = VA_LABEL["arousal"])
save_tbl(bind_rows(hv, ha) |> select(measure, bin, mid, share), "distributions_2026", "Weighted distributions, 2026: valence toward AI technology (bins of 0.1) and arousal (bins of 5)")
aro_ramp <- grDevices::colorRampPalette(c("#DADAEB", "#3F007D"))(20)          # arousal: light (calm) to dark (heated)
hd <- bind_rows(hv |> mutate(half = 0.045, fill = BAND_COL[band_of(mid)]),
                ha |> mutate(half = 2.25, fill = aro_ramp[findInterval(mid, seq(0, 100, 5))])) |>
  mutate(measure = factor(measure, VA_LABEL[c("arousal", "valence_ai_technology")]))
p <- ggplot(hd) + geom_rect(aes(xmin = mid - half, xmax = mid + half, ymin = 0, ymax = share, fill = fill)) +
  geom_blank(data = tibble(measure = factor(VA_LABEL[c("arousal", "arousal", "valence_ai_technology", "valence_ai_technology")], levels(hd$measure)),
                           x = c(0, 100, -1, 1)), aes(x = x)) +
  facet_wrap(~ measure, scales = "free_x") + scale_fill_identity() +
  scale_x_continuous(expand = c(0, 0)) + scale_y_continuous(labels = pct, expand = expansion(mult = c(0, 0.05))) +
  labs(title = "Distribution of arousal and valence, all sampled subreddits, Jan-Oct 2026",
       subtitle = "Arousal shaded light (calm) to dark (heated); valence in its five bands, red negative to blue positive",
       x = NULL, y = "Share of texts",
       caption = cap_cat(sprintf(" 2026 (Jan-Oct): %s texts about AI; valence toward AI technology: %s texts.",
                                 format(nrow(d26), big.mark = ","), format(sum(!is.na(d26$valence_ai_technology)), big.mark = ",")),
                         ci = FALSE, width = 140)) + th + theme(panel.spacing = unit(18, "pt"))
save_fig(p, "16_distributions_2026", 7.2, 3.4, "Weighted distributions of valence toward AI technology and of arousal, 2026")

bcols <- paste0("b_", gsub(" ", "_", BANDS))
band_tbl <- function(by) west(cat_t, bcols, by, domain = ai_c & !is.na(cat_t$band_ai)) |>
  mutate(band = factor(gsub("_", " ", sub("^b_", "", measure)), BANDS))
bp <- band_tbl("period") |> order_periods()
bb <- band_tbl("broad") |> mutate(broad = factor(broad, BROAD_ORDER))
save_tbl(bind_rows(bp |> mutate(by = "period", group = as.character(period)), bb |> mutate(by = "broad category", group = as.character(broad))) |>
           select(by, group, band, est, se, lo, hi, n), "valence_ai_technology_bands",
         "Valence toward AI technology in five bands, by period and by broad category")
band_plot <- function(d, ycol, title, file, what) {
  st <- position_stack(reverse = TRUE)                              # very negative on the left
  p <- ggplot(d, aes(est, rev_f(.data[[ycol]]), fill = band)) + geom_col(width = 0.7, position = st) +
    geom_text(data = mid_stack(d, ycol, "band", "est") |> filter(est >= 0.04),
              aes(x = .mid, label = pct(est), colour = band %in% c("very negative", "very positive")), size = 2.4, show.legend = FALSE) +
    scale_colour_manual(values = c(`TRUE` = "white", `FALSE` = "grey15"), guide = "none") +
    scale_fill_manual(values = BAND_COL, name = NULL, labels = BAND_KEY) +
    scale_x_continuous(labels = pct, limits = c(0, 1.0001), expand = c(0, 0)) + coord_cartesian(clip = "off") +
    guides(fill = guide_legend(nrow = 1)) +
    labs(title = title, subtitle = "Texts that evaluate AI technology, by valence band",
         x = NULL, y = NULL, caption = cap_cat(ci = FALSE)) + th + theme(plot.margin = margin(6, 22, 6, 6))
  save_fig(p, file, 7.2, if (ycol == "broad") 3.8 else 3.4, what)
}
band_plot(bp, "period", "Valence toward AI technology over time", "17_valence_ai_technology_by_period", "Valence toward AI technology in five bands by period")
band_plot(bb, "broad", "Valence toward AI technology by community type", "18_valence_ai_technology_by_broad", "Valence toward AI technology in five bands by broad category")

# --------------------------------------------------------------------------- 3. discrete emotions

ecols <- paste0("e_", emotion_codes)
lab_e <- function(d) d |> mutate(emotion = sub("^e_", "", measure), emotion_label = factor(EMO_LABEL[emotion], EMO_LABEL))
e_all <- scoped(ecols) |> lab_e()
save_tbl(e_all |> filter(scope == "All communities") |> select(emotion, emotion_label, est, se, lo, hi, n), "emotions_overall",
         "Discrete emotions (and none) as shares of texts about AI, all communities (adds to 100%)")
save_tbl(e_all |> select(scope, emotion, emotion_label, est, se, lo, hi, n), "emotions_overall_by_scope", "Discrete emotions, all communities and outside AI communities")
p <- ggplot(e_all, aes(est, rev_f(emotion_label), colour = scope)) +
  geom_errorbar(aes(xmin = lo, xmax = hi), orientation = "y", width = 0.3, linewidth = 0.4, position = position_dodge(width = 0.6)) +
  geom_point(size = 1.6, position = position_dodge(width = 0.6)) +
  scale_colour_manual(values = SCOPE_COL, name = NULL) + scale_x_continuous(labels = pct, limits = c(0, ceil_to(e_all$hi, 0.1)), expand = c(0, 0)) +
  labs(title = "Discrete emotions in texts about AI", subtitle = "Share of texts about AI; one dominant emotion per text, or none",
       x = NULL, y = NULL, caption = cap_cat()) + th
save_fig(p, "19_emotions_overall", 6.4, 4, "Distribution of discrete emotions, all communities vs outside AI communities")
e_per <- west(cat_t, ecols, "period", domain = ai_c) |> lab_e() |> order_periods()
save_tbl(e_per |> select(period, emotion, emotion_label, est, se, lo, hi, n), "emotions_by_period", "Discrete emotions by period, all communities")
p <- heat(e_per, "period", "emotion_label", "Discrete emotions over time, all communities", "Share of texts about AI (%)",
          cap_cat(grey_note, ci = FALSE, width = 105), label_fun = dp(2)) +
  scale_y_discrete(limits = rev)
save_fig(p, "20_emotions_by_period", 6, 4.6, "Emotion x period heatmap")
e_br <- west(cat_t, ecols, "broad", domain = ai_c & y26) |> lab_e() |> mutate(broad = factor(broad, BROAD_ORDER))
save_tbl(e_br |> select(broad, emotion, emotion_label, est, se, lo, hi, n), "emotions_by_broad_2026", "Discrete emotions by broad category, 2026")
p <- heat(e_br, "broad", "emotion_label", "Discrete emotions by community type, 2026", "Share of texts about AI (%)",
          cap_cat(paste0(" 2026 (Jan-Oct) only.", grey_note), ci = FALSE, width = 115), label_fun = dp(2), label_size = 2.2) +
  scale_y_discrete(limits = rev)
save_fig(p, "21_emotions_by_broad_2026", 6.6, 4.6, "Emotion x broad category heatmap, 2026")
emo_cols <- setdiff(ecols, "e_none")
e_tg <- bind_rows(lapply(target_codes, function(tc) {
  dom <- ai_c & y26 & cat_t[[paste0("et_", tc)]] %in% 1
  west(cat_t, emo_cols, domain = dom) |> mutate(target = tc)
})) |> lab_e() |> mutate(target_label = target_label(target))
save_tbl(e_tg |> select(target, target_label, emotion, emotion_label, est, se, lo, hi, n), "emotions_by_target_2026",
         "Emotions directed at each target, 2026: of the texts whose emotion is aimed at the target, the share with each emotion")
tg_keep <- e_tg |> group_by(target) |> summarise(n = first(n)) |> filter(n >= MIN_N) |> pull(target)
p <- heat(e_tg |> filter(target %in% tg_keep), "emotion_label", "target_label", "Which emotions are aimed at whom (2026)",
          "Of texts whose emotion is aimed at the target, share with each emotion (%; rows add to 100)",
          cap_cat(paste0(" 2026 (Jan-Oct) only.", grey_note), ci = FALSE, width = 130),
          legend = "Share of texts aimed at the target", label_fun = dp(2), label_size = 2.1)
save_fig(p, "22_emotions_by_target_2026", 7.4, 2.4 + 0.3 * length(tg_keep), "Target x emotion heatmap, 2026 (rows: emotion targets)")

# --------------------------------------------------------------------------- 4. topics and affect

ta <- bind_rows(lapply(topic_codes, function(tc) {
  dom <- ai_c & cat_t[[paste0("t_", tc)]] %in% 1
  west(cat_t, c("arousal", "text_valence", "valence_ai_technology", ecols), domain = dom) |> mutate(topic = tc)
})) |> mutate(topic_label = unname(topic_label[topic]))
save_tbl(ta |> select(topic, topic_label, measure, est, se, lo, hi, n), "topics_affect",
         "By topic: mean arousal, mean valence, valence toward AI technology, and each emotion's share")
dom_e <- ta |> filter(grepl("^e_", measure), measure != "e_none") |> group_by(topic, topic_label) |> slice_max(est, n = 1, with_ties = FALSE) |>
  transmute(dominant_emotion = sub("^e_", "", measure), dominant_share = est) |>
  left_join(ta |> filter(measure == "e_none") |> transmute(topic, share_none = est), by = "topic")
save_tbl(dom_e |> ungroup(), "topics_dominant_emotion", "Dominant discrete emotion by topic (excluding none), with the share coded none")
tav <- ta |> filter(measure %in% c("arousal", "valence_ai_technology"), n >= MIN_N)
ta_n <- tav |> filter(measure == "arousal") |> select(topic, n_topic = n)
ta_ord <- tav |> filter(measure == "valence_ai_technology") |> arrange(est) |> pull(topic)
tav <- tav |> inner_join(ta_n, by = "topic") |> filter(topic %in% ta_ord) |>
  mutate(label = sprintf("%s (n = %s)", topic_label, format(n_topic, big.mark = ",", trim = TRUE)),
         label = factor(label, unique(label[order(match(topic, ta_ord))])), measure = ifelse(measure == "arousal", "a", "v"))
va_dots(tav, "label", "Valence toward AI technology and arousal by topic",
        sprintf("Topics (from LLM classification) with %d+ texts; n = texts about AI with the topic", MIN_N), "23_topics_valence_arousal", 6.4,
        "Valence toward AI technology and arousal by topic", cap_cat(width = 130),
        VA_LABEL[["valence_ai_technology"]], "Arousal (0-100)")
te <- ta |> filter(grepl("^e_", measure)) |> lab_e()
p <- heat(te |> mutate(topic_label = factor(topic_label, ord)), "emotion_label", "topic_label", "Emotions by topic",
          "Share of texts about AI with the topic (%; rows add to 100 with none; topics and emotions from LLM classification)", cap_cat(grey_note, ci = FALSE, width = 130),
          legend = "Share of the topic's texts", label_fun = dp(1), label_size = 2.1)
save_fig(p, "24_topics_emotions", 7.2, 7, "Topic x emotion heatmap")

fl <- west(cat_t, c("seeks_information", "anti_ai_insult"), "broad", domain = ai_c) |> mutate(broad = factor(broad, BROAD_ORDER))
save_tbl(bind_rows(scoped(c("seeks_information", "anti_ai_insult")) |> rename(group = scope), fl |> rename(group = broad) |> mutate(group = as.character(group))) |>
           select(group, measure, est, se, lo, hi, n), "flags", "Information seeking and anti-AI insults, all communities, outside AI communities and by broad category")

# --------------------------------------------------------------------------- README

reg_d <- bind_rows(lapply(registry, function(r) tibble(file = r[["file"]], what = r[["what"]])))
writeLines(c(sprintf("# Results of the full run: %s", basename(run_dir)), "",
             sprintf("Written %s by `scripts/25_results.R` from `%s`.", format(Sys.time(), "%Y-%m-%d %H:%M"), run_dir), "",
             "Weighted to the population of AI texts with one combined design (focal subreddits by their focal cells, the rest of each",
             "category by its category-tier texts; scripts/full_run_data.R). Shares are of texts about AI; topics can",
             sprintf("overlap. Every table has est, se, 95%% interval (lo, hi) and n (texts in the sample). Heatmap cells under %d texts are grey.", MIN_N), "",
             "| File | What it shows |", "|---|---|", sprintf("| `%s` | %s |", reg_d$file, reg_d$what)),
           file.path(out, "results_index.md"))
cat(sprintf("%d tables and %d figures in %.0f s\n-> %s\n", sum(grepl("^tables", reg_d$file)), sum(grepl("^figures", reg_d$file)),
            as.numeric(difftime(Sys.time(), t0, units = "secs")), out))
