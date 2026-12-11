# 19_lda.R: LDA topic model on the same sample as the embedding topic model (robustness check).
# Provenance: COMM_5500_Project-Analysis scripts/03_lda.R (commit cfa247e), brought here on 11 Dec 2026. Unchanged apart from
# paths (one working folder, work_root, in place of source_root), script numbers and file names.
#
#   Rscript scripts/19_lda.R --quick                 # small test: 300 Gibbs iterations
#   Rscript scripts/19_lda.R                         # k = 15, Gibbs, the pooled sample of the latest full 09 run
#   Rscript scripts/19_lda.R --k 10                  # another k (match the BERTopic k being compared)
#   Rscript scripts/19_lda.R --label all_sample      # the sample of a 09_topics.py --sample-only run
#   or in R / RStudio / VS Code: source("scripts/19_lda.R") with the repo folder as working directory
#
# Options: --config <paths.yaml>, --label <09 run label> (default all), --k <topics> (default 15),
#          --alpha-constant <c> (alpha = c / k; default 5), --iter, --burnin, --thin, --seed (default 100),
#          --min-docfreq <n> (default: the rule 09 uses), --docs pooled|per_subreddit, --quick
#
# Reads the sample 09_topics.py saved (laptop, <work_root>/topics/latest/<label>/sample/):
#   sample_texts.parquet   the documents BERTopic was fitted on, already cleaned, lower-cased, lemmatized and
#                          tokenized, stopwords removed (the `tokens` column). So nothing is cleaned here: both
#                          models see exactly the same documents and the same words.
#   doc_topics.parquet     (if 09 ran the models) BERTopic's topic for each document, for the comparison below
#
# Steps:
#   1. Documents: the pooled sample (default; up to 1,000 texts per subreddit x period, the documents of the pooled
#      BERTopic model) or the per-subreddit samples, from the discovery half only.
#   2. Document-feature matrix from `tokens` (quanteda), unigrams. Words in fewer than --min-docfreq documents are
#      dropped, by the same rule as BERTopic's label vocabulary: max(2, min(5, documents / 200)). Documents left
#      with no words are dropped (LDA cannot fit them) and counted.
#   3. LDA (topicmodels), Gibbs sampling, k topics, alpha = alpha_constant / k, seed fixed.
#   4. Outputs to read and to compare with BERTopic.
#
# Writes one folder per run, never overwritten: <work_root>/lda/runs/<YYYYMMDD_HHMMSS>_<label>_k<k>/ and
# latest/<label>_k<k>/, copied to <outputs_root>/lda/ (default this repo's outputs/) without the .parquet files:
#   topics.csv              topic, documents (most likely topic), share (mean topic probability), top 10 words,
#                           blank label and description columns to fill in
#   topic_terms_top25.csv   the 25 most probable words per topic, with probabilities
#   examples.csv            the 10 documents with the highest probability of each topic (snippets) to read
#   shares.csv              topic shares by subreddit x period: share of documents (most likely topic, comparable
#                           with BERTopic's one-topic-per-text shares) and mean probability
#   compare_bertopic.csv    LDA topic x BERTopic topic: documents in common, and for each LDA topic the BERTopic
#                           topic it overlaps most (if BERTopic's doc_topics.parquet is there)
#   doc_topics.parquet      id, subreddit, kind, month, period, flags, most likely topic and its probability, and
#                           every topic's probability (prob_1 ... prob_k; laptop only)
#   run_info.json           settings, documents, vocabulary, agreement with BERTopic (ARI, NMI), time
#
# Packages: install.packages(c("arrow", "dplyr", "tidyr", "readr", "yaml", "jsonlite", "quanteda", "topicmodels"))

suppressPackageStartupMessages({
  library(arrow); library(dplyr); library(tidyr); library(readr); library(yaml); library(jsonlite)
  library(quanteda); library(topicmodels)
})

SNIPPET <- 400

# --------------------------------------------------------------------------- options and paths

args <- commandArgs(trailingOnly = TRUE)
opt <- function(name, default = NULL) {
  i <- which(args == paste0("--", name))
  if (length(i)) args[i + 1] else default
}
flag <- function(name) paste0("--", name) %in% args

find_repo <- function() {
  f <- sub("--file=", "", grep("--file=", commandArgs(FALSE), value = TRUE))           # Rscript
  if (!length(f)) f <- tryCatch(sys.frame(1)$ofile, error = function(e) NULL)           # source()
  if (length(f) && nzchar(f[1])) return(normalizePath(file.path(dirname(f[1]), "..")))
  wd <- getwd()                                                                          # line by line
  if (file.exists(file.path(wd, "scripts", "19_lda.R"))) return(normalizePath(wd))
  if (basename(wd) == "scripts") return(normalizePath(file.path(wd, "..")))
  stop("Run from the repo folder (setwd() to the reddit-ai-politicization repo) or source the script by its path.")
}
repo <- find_repo()
cfg_path <- opt("config", file.path(repo, "config", "paths.yaml"))
if (!file.exists(cfg_path)) stop(cfg_path, " not found: copy config/paths.example.yaml to config/paths.yaml and edit it")
cfg <- read_yaml(cfg_path)
if (is.null(cfg$work_root)) stop("Set work_root in ", cfg_path)
outputs_root <- if (!is.null(cfg$outputs_root)) cfg$outputs_root else file.path(repo, "outputs")

# Model settings
quick <- flag("quick")
my_k_val <- as.integer(opt("k", "15"))                      # number of topics: match the BERTopic k compared with
my_method <- "Gibbs"                                         # Gibbs sampling (the alternative is "VEM")
my_alpha_constant <- as.numeric(opt("alpha-constant", "5"))  # alpha = constant / k: lower = fewer topics per document
my_alpha <- my_alpha_constant / my_k_val
my_seed <- as.integer(opt("seed", "100"))
gibbs_iter <- as.integer(opt("iter", if (quick) "300" else "2000"))     # Gibbs draws after burn-in
gibbs_burnin <- as.integer(opt("burnin", if (quick) "100" else "1000")) # draws discarded while the chain settles
gibbs_thin <- as.integer(opt("thin", "100"))                            # keep every nth draw
docs_set <- opt("docs", "pooled")
if (!docs_set %in% c("pooled", "per_subreddit")) stop("--docs must be pooled or per_subreddit")
label <- opt("label", "all")

sample_dir <- file.path(cfg$work_root, "topics", "latest", label, "sample")
sample_path <- file.path(sample_dir, "sample_texts.parquet")
if (!file.exists(sample_path)) stop("Not found: ", sample_path,
                                    "\nRun python scripts/09_topics.py (or --sample-only, then --label all_sample)")
started <- Sys.time()

# --------------------------------------------------------------------------- 1. documents

docs <- read_parquet(sample_path)
docs <- if (docs_set == "pooled") filter(docs, in_pooled) else filter(docs, in_per_subreddit)
cat(sprintf("%s documents (%s sample of %s) from %s\n", format(nrow(docs), big.mark = ","), docs_set, label, sample_dir))

# --------------------------------------------------------------------------- 2. document-feature matrix

# The tokens are already cleaned, lemmatized and stopword-free (09_topics.py), so they are only split on spaces
data.corpus <- corpus(docs, docid_field = "id", text_field = "tokens")
data_dfm <- dfm(tokens(data.corpus, what = "fastestword"), tolower = FALSE)
min_docfreq <- as.integer(opt("min-docfreq", max(2, min(5, nrow(docs) %/% 200))))   # BERTopic's label rule
vocab_before <- nfeat(data_dfm)
data_dfm <- dfm_trim(data_dfm, min_docfreq = min_docfreq, docfreq_type = "count")
empty <- ntoken(data_dfm) == 0
data_dfm <- data_dfm[!empty, ]
cat(sprintf("Vocabulary: %s words (%s before dropping words in fewer than %d documents); %d empty documents dropped\n",
            format(nfeat(data_dfm), big.mark = ","), format(vocab_before, big.mark = ","), min_docfreq, sum(empty)))

# --------------------------------------------------------------------------- 3. LDA

cat(sprintf("LDA: k = %d, %s, alpha = %.3g (%g / k), %d burn-in + %d iterations, seed %d ...\n",
            my_k_val, my_method, my_alpha, my_alpha_constant, gibbs_burnin, gibbs_iter, my_seed))
t0 <- Sys.time()
tm <- LDA(convert(data_dfm, to = "topicmodels"),
          k = my_k_val,
          method = my_method,
          control = list(alpha = my_alpha, seed = my_seed, burnin = gibbs_burnin, iter = gibbs_iter, thin = gibbs_thin))
fit_minutes <- as.numeric(difftime(Sys.time(), t0, units = "mins"))
cat(sprintf("  fitted in %.1f min\n", fit_minutes))
print(get_terms(tm, 10))

# --------------------------------------------------------------------------- 4. outputs

beta <- exp(tm@beta)                               # topic x word probabilities
colnames(beta) <- tm@terms
gamma <- tm@gamma                                  # document x topic probabilities
doc_ids <- tm@documents
top_terms <- function(k, n) names(sort(beta[k, ], decreasing = TRUE))[seq_len(n)]

d <- docs[match(doc_ids, docs$id), ] |>
  select(id, subreddit, category, kind, month, period, ai, has_issue, general_only, words, text_clean)
d$topic <- max.col(gamma, ties.method = "first")   # the most likely topic (1 to k)
d$topic_prob <- gamma[cbind(seq_len(nrow(gamma)), d$topic)]

topics <- tibble(
  topic = seq_len(my_k_val),
  documents = tabulate(d$topic, nbins = my_k_val),
  share_documents = round(documents / nrow(d), 4),
  share_probability = round(colMeans(gamma), 4),
  top_terms = vapply(seq_len(my_k_val), function(k) paste(top_terms(k, 10), collapse = ", "), character(1)),
  label = "", description = "")

terms25 <- bind_rows(lapply(seq_len(my_k_val), function(k) {
  w <- sort(beta[k, ], decreasing = TRUE)[1:25]
  tibble(topic = k, rank = 1:25, term = names(w), probability = round(unname(w), 5))
}))

snip <- function(x) ifelse(nchar(x) > SNIPPET, paste0(substr(x, 1, SNIPPET), "..."), x)
examples <- bind_rows(lapply(seq_len(my_k_val), function(k) {
  o <- order(gamma[, k], decreasing = TRUE)[1:min(10, nrow(gamma))]
  tibble(topic = k, rank = seq_along(o), probability = round(gamma[o, k], 3), id = d$id[o],
         subreddit = d$subreddit[o], period = d$period[o], text = snip(d$text_clean[o]))
}))

# Shares within each subreddit x period cell (the sample is random within cells, so shares are estimated there)
gamma_df <- as_tibble(gamma, .name_repair = ~ paste0("prob_", seq_len(my_k_val)))   # prob_1 ... prob_k
cells <- bind_cols(d |> select(subreddit, period, topic), gamma_df)
share_docs <- cells |> count(subreddit, period, topic) |>
  group_by(subreddit, period) |> mutate(documents_in_cell = sum(n), share_documents = n / documents_in_cell) |>
  ungroup() |> rename(documents = n)
share_prob <- cells |> group_by(subreddit, period) |> summarise(across(starts_with("prob_"), mean), .groups = "drop") |>
  pivot_longer(starts_with("prob_"), names_to = "topic", values_to = "share_probability") |>
  mutate(topic = as.integer(sub("prob_", "", topic)))
shares <- full_join(share_docs, share_prob, by = c("subreddit", "period", "topic")) |>
  mutate(documents = coalesce(documents, 0L), share_documents = round(coalesce(share_documents, 0), 4),
         share_probability = round(share_probability, 4)) |>
  group_by(subreddit, period) |> mutate(documents_in_cell = max(documents_in_cell, na.rm = TRUE)) |> ungroup() |>
  arrange(subreddit, period, topic)

# Agreement with BERTopic on the same documents (adjusted Rand index and normalised mutual information)
ari <- function(a, b) {
  tab <- table(a, b); n <- sum(tab); c2 <- function(x) sum(choose(x, 2))
  idx <- c2(tab); ea <- c2(rowSums(tab)); eb <- c2(colSums(tab)); exp_ <- ea * eb / choose(n, 2)
  (idx - exp_) / ((ea + eb) / 2 - exp_)
}
nmi <- function(a, b) {
  p <- table(a, b) / length(a); pa <- rowSums(p); pb <- colSums(p); nz <- p > 0
  mi <- sum(p[nz] * log(p[nz] / outer(pa, pb)[nz]))
  h <- function(x) -sum(x[x > 0] * log(x[x > 0]))
  mi / sqrt(h(pa) * h(pb))
}
bert_path <- file.path(cfg$work_root, "topics", "latest", label, "doc_topics.parquet")
compare <- NULL; agreement <- list(note = "BERTopic doc_topics.parquet not found: run 09_topics.py without --sample-only")
if (file.exists(bert_path)) {
  bert <- read_parquet(bert_path)
  bert <- if (docs_set == "pooled") filter(bert, model == "pooled") else filter(bert, model != "pooled")
  bert_col <- if (paste0("topic_k", my_k_val) %in% names(bert)) paste0("topic_k", my_k_val) else "topic"
  both <- inner_join(d |> select(id, lda = topic), bert |> select(id, bertopic = all_of(bert_col)), by = "id")
  compare <- both |> count(lda, bertopic, name = "documents") |>
    group_by(lda) |> mutate(share_of_lda_topic = round(documents / sum(documents), 3)) |> ungroup() |>
    group_by(lda) |> mutate(best_match = documents == max(documents)) |> ungroup() |>
    arrange(lda, desc(documents))
  agreement <- list(bertopic_column = bert_col, documents_compared = nrow(both),
                    ari = round(ari(both$lda, both$bertopic), 3), nmi = round(nmi(both$lda, both$bertopic), 3))
  cat(sprintf("Agreement with BERTopic (%s) on %s documents: ARI %.3f, NMI %.3f\n", bert_col,
              format(nrow(both), big.mark = ","), agreement$ari, agreement$nmi))
}

# --------------------------------------------------------------------------- write

run_name <- sprintf("%s_%s_k%d", format(started, "%Y%m%d_%H%M%S"), label, my_k_val)
if (docs_set != "pooled") run_name <- paste0(run_name, "_", docs_set)
root <- file.path(cfg$work_root, "lda")
run_dir <- file.path(root, "runs", run_name)
n <- 2
while (dir.exists(run_dir)) { run_dir <- file.path(root, "runs", paste0(run_name, "_", n)); n <- n + 1 }
dir.create(run_dir, recursive = TRUE)

write_excel_csv(topics, file.path(run_dir, "topics.csv"))
write_csv(terms25, file.path(run_dir, "topic_terms_top25.csv"))
write_excel_csv(examples, file.path(run_dir, "examples.csv"))
write_csv(shares, file.path(run_dir, "shares.csv"))
if (!is.null(compare)) write_csv(compare, file.path(run_dir, "compare_bertopic.csv"))
write_parquet(bind_cols(d |> select(-text_clean), gamma_df), file.path(run_dir, "doc_topics.parquet"))
write_json(list(
  run = basename(run_dir), started = format(started, "%Y-%m-%dT%H:%M:%S"),
  finished = format(Sys.time(), "%Y-%m-%dT%H:%M:%S"), command = c("19_lda.R", args),
  sample = sample_path, docs = docs_set,
  settings = list(k = my_k_val, method = my_method, alpha_constant = my_alpha_constant, alpha = my_alpha,
                  delta = tm@control@delta, seed = my_seed, burnin = gibbs_burnin, iter = gibbs_iter,
                  thin = gibbs_thin, min_docfreq = min_docfreq),
  documents = nrow(d), empty_documents_dropped = sum(empty), vocabulary = nfeat(data_dfm),
  vocabulary_before_trim = vocab_before, tokens = sum(ntoken(data_dfm)), log_likelihood = as.numeric(logLik(tm)),
  fit_minutes = round(fit_minutes, 2), agreement_with_bertopic = agreement),
  file.path(run_dir, "run_info.json"), auto_unbox = TRUE, pretty = TRUE)

latest_name <- sub("^\\d{8}_\\d{6}_", "", basename(run_dir))
tables <- setdiff(list.files(run_dir), "doc_topics.parquet")
for (dest in c(file.path(root, "latest", latest_name), file.path(outputs_root, "lda", "runs", basename(run_dir)),
               file.path(outputs_root, "lda", "latest", latest_name))) {
  local <- startsWith(dest, root)
  dir.create(dest, recursive = TRUE, showWarnings = FALSE)
  files <- if (local) list.files(run_dir) else tables
  ok <- suppressWarnings(file.copy(file.path(run_dir, files), dest, overwrite = TRUE))
  if (!all(ok)) cat("  Not updated (open in Excel?):", file.path(dest, files[!ok]), "\n")
}
cat(sprintf("Done in %.1f min -> %s\nStart with topics.csv and examples.csv; compare_bertopic.csv for the overlap.\n",
            as.numeric(difftime(Sys.time(), started, units = "mins")), run_dir))

# --------------------------------------------------------------------------- 5. charts (as in the BERTopic script)
#
# The same charts as 09_topics.py makes for a BERTopic model, for this LDA run:
#   wordclouds.png, wordclouds/topic_<k>.png   the 25 most probable words per topic (size = probability)
#   shared_terms.png                           words in the top 25 of three or more topics
#   topic_similarity.png                       how similar the topics are (cosine of their word distributions;
#                                              high = candidates to merge)
#   topic_map.png                              intertopic distance map (as in LDAvis): topics placed by how different
#                                              their word distributions are, circle size = share of documents
#                                              (in place of BERTopic's map of the texts)
#   shares.png, shares_by_period.png           topic shares (most likely topic) by subreddit and by period
#   compare_bertopic.png                       LDA topic x BERTopic topic: share of each LDA topic's documents
# Written to the run folder and copied to <outputs_root>/lda/runs/<run>/ and lda/latest/<name>/.
#
# Pasted at the end of 19_lda.R it charts the run just made. Run on its own (Rscript, or select and run in RStudio
# with the repo folder as working directory) it charts the latest run: set CHART_RUN below to chart another folder,
# or pass --label / --k / --docs as for 19_lda.R.
#
# Extra packages: install.packages(c("ggplot2", "wordcloud"))

CHART_RUN <- NULL   # e.g. "C:/.../lda/runs/20261205_131500_all_k15"; NULL = this run or the latest

suppressPackageStartupMessages({
  library(arrow); library(dplyr); library(tidyr); library(readr); library(yaml); library(jsonlite); library(ggplot2)
})

local({
  args <- commandArgs(trailingOnly = TRUE)
  opt <- function(name, default = NULL) { i <- which(args == paste0("--", name)); if (length(i)) args[i + 1] else default }

  # ---- where the run is
  if (!exists("cfg", inherits = TRUE)) {
    cfg_path <- opt("config", file.path(getwd(), "config", "paths.yaml"))
    if (!file.exists(cfg_path)) stop(cfg_path, " not found: run from the repo folder, or pass --config")
    cfg <- read_yaml(cfg_path)
  }
  outputs_root <- if (!is.null(cfg$outputs_root)) cfg$outputs_root else file.path(getwd(), "outputs")
  dir <- if (!is.null(CHART_RUN)) CHART_RUN else if (exists("run_dir", inherits = TRUE)) run_dir else {
    name <- sprintf("%s_k%s", opt("label", "all"), opt("k", "15"))
    if (opt("docs", "pooled") != "pooled") name <- paste0(name, "_", opt("docs"))
    file.path(cfg$work_root, "lda", "latest", name)
  }
  for (f in c("doc_topics.parquet", "topics.csv", "topic_terms_top25.csv", "run_info.json"))
    if (!file.exists(file.path(dir, f))) stop("Not found: ", file.path(dir, f), " (run 19_lda.R first, or set CHART_RUN)")
  info <- fromJSON(file.path(dir, "run_info.json"))
  k <- info$settings$k
  name <- sprintf("LDA, %s documents (k = %d)", info$docs, k)
  cat("Charts for", dir, "\n")

  docs <- read_parquet(file.path(dir, "doc_topics.parquet"))
  terms <- read_csv(file.path(dir, "topic_terms_top25.csv"), show_col_types = FALSE)
  topics <- read_csv(file.path(dir, "topics.csv"), show_col_types = FALSE)
  top3 <- vapply(seq_len(k), function(t) paste(head(terms$term[terms$topic == t], 3), collapse = ", "), "")
  tlab <- paste0(seq_len(k), ": ", top3)
  made <- character()
  save <- function(p, file, w, h) {
    ggsave(file.path(dir, file), p, width = w, height = h, dpi = 200, bg = "white")
    made <<- c(made, file)
  }

  # ---- word clouds: a grid of every topic, and one image per topic
  if (requireNamespace("wordcloud", quietly = TRUE)) {
    cloud <- function(t, scale) {           # one topic's cloud; returns TRUE if all 25 words fitted
      d <- terms[terms$topic == t, ]
      fitted <- TRUE
      set.seed(0)
      withCallingHandlers(
        wordcloud::wordcloud(d$term, d$probability, scale = scale, min.freq = 0, max.words = 25, random.order = FALSE,
                             rot.per = 0.1, colors = viridisLite::viridis(8, end = 0.9)),
        warning = function(w) if (grepl("could not be fit", conditionMessage(w))) { fitted <<- FALSE; invokeRestart("muffleWarning") })
      fitted
    }
    # the largest word size at which all 25 words fit a panel of this size (tried off screen, shrinking by 10%)
    fit <- function(t, w, h, mar, start) {
      s <- start
      repeat {
        pdf(NULL, width = w, height = h); par(mar = mar)
        ok <- cloud(t, s); dev.off()
        if (ok || s[1] < 1.2) return(s)
        s <- s * 0.9
      }
    }
    cols <- if (k > 9) 4 else 3
    rows <- ceiling(k / cols)
    PW <- 3.1; PMAR <- c(0, 0, 1.1, 0)                  # square panels, room only for the topic title
    png(file.path(dir, "wordclouds.png"), width = cols * PW, height = rows * PW + 0.45, units = "in", res = 200)
    par(mfrow = c(rows, cols), mar = PMAR, oma = c(0, 0, 2, 0))
    for (t in seq_len(rows * cols)) {
      if (t <= k) {
        cloud(t, fit(t, PW, PW, PMAR, c(6, 1)))
        title(paste("Topic", t), cex.main = 1.1, font.main = 2, line = 0.2)
      } else plot.new()
    }
    mtext(paste0(name, ": top 25 words per topic (size = probability)"), outer = TRUE, cex = 1.2, line = 0.5)
    dev.off()
    made <- c(made, "wordclouds.png")
    dir.create(file.path(dir, "wordclouds"), showWarnings = FALSE)
    for (t in seq_len(k)) {               # one image per topic, for reading closely or a slide
      sc <- fit(t, 5, 5, c(0, 0, 0, 0), c(10, 1.5))
      png(file.path(dir, "wordclouds", sprintf("topic_%02d.png", t)), width = 5, height = 5, units = "in", res = 200)
      par(mar = c(0, 0, 0, 0)); cloud(t, sc); dev.off()
    }
  } else cat("  (word clouds skipped: install.packages(\"wordcloud\"))\n")

  # ---- words shared by three or more topics' top 25
  shared <- terms |> group_by(term) |> summarise(topics = list(sort(topic)), n_topics = n(), .groups = "drop") |>
    filter(n_topics >= 3) |> arrange(desc(n_topics), term)
  write_csv(shared |> mutate(topics = vapply(topics, paste, "", collapse = ", ")), file.path(dir, "shared_terms.csv"))
  made <- c(made, "shared_terms.csv")
  if (nrow(shared)) {
    sh <- head(shared, 40) |> unnest(topics) |> mutate(term = factor(term, levels = rev(head(shared$term, 40))))
    p <- ggplot(sh, aes(topics, term)) + geom_point(colour = "#2b6cb0", size = 2) +
      scale_x_continuous(breaks = seq_len(k), limits = c(0.5, k + 0.5)) +
      labs(x = "topic", y = NULL, title = paste0(name, ": words in the top 25 of three or more topics")) +
      theme_minimal(10) + theme(panel.grid.minor = element_blank())
    save(p, "shared_terms.png", 0.45 * k + 3, 0.28 * nlevels(sh$term) + 1.5)
  }

  # ---- topic similarity: cosine of the topic-word distributions (full ones if the model is in memory)
  B <- if (exists("beta", inherits = TRUE) && is.matrix(beta) && nrow(beta) == k) beta else {
    terms |> select(topic, term, probability) |> pivot_wider(names_from = term, values_from = probability, values_fill = 0, values_fn = sum) |>
      arrange(topic) |> select(-topic) |> as.matrix()
  }
  basis <- if (exists("beta", inherits = TRUE) && is.matrix(beta) && nrow(beta) == k) "all words" else "their top 25 words"
  Bn <- B / sqrt(rowSums(B^2))
  sim <- Bn %*% t(Bn); diag(sim) <- NA
  sd <- expand.grid(i = seq_len(k), j = seq_len(k)) |> mutate(v = sim[cbind(i, j)])
  cut <- quantile(sd$v, 0.85, na.rm = TRUE)
  p <- ggplot(sd, aes(j, i, fill = v)) + geom_tile() +
    geom_text(aes(label = ifelse(is.na(v), "", sprintf("%.2f", v)), colour = !is.na(v) & v > cut), size = 1.9) +
    scale_colour_manual(values = c(`TRUE` = "white", `FALSE` = "black"), guide = "none") +
    scale_fill_gradient(low = "#f7fbff", high = "#08306b", na.value = "grey85", name = "cosine\nsimilarity") +
    scale_y_reverse(breaks = seq_len(k), labels = tlab, expand = c(0, 0)) +
    scale_x_continuous(breaks = seq_len(k), expand = c(0, 0)) +
    labs(x = NULL, y = NULL, title = paste0(name, ": how similar the topics are (high = candidates to merge)"),
         subtitle = paste("Cosine similarity of the topics' word distributions, over", basis)) +
    theme_minimal(9) + theme(panel.grid = element_blank(), axis.text.y = element_text(size = 7))
  save(p, "topic_similarity.png", 0.5 * k + 5, 0.4 * k + 2)

  # ---- intertopic distance map (as in LDAvis): topics placed by how different their word distributions are
  # (Jensen-Shannon distance, scaled to two dimensions), circle size = the topic's share of documents
  P <- B / rowSums(B)
  js <- function(p, q) { m <- (p + q) / 2; kl <- function(a, b) sum(ifelse(a > 0, a * log(a / b), 0)); sqrt((kl(p, m) + kl(q, m)) / 2) }
  D <- matrix(0, k, k)
  for (i in seq_len(k)) for (j in seq_len(k)) if (i < j) D[i, j] <- D[j, i] <- js(P[i, ], P[j, ])
  xy <- cmdscale(D, k = 2)
  docs_share <- tabulate(docs$topic, nbins = k) / nrow(docs)
  md <- tibble(x = xy[, 1], y = xy[, 2], topic = seq_len(k), share = docs_share, lab = tlab)
  p <- ggplot(md, aes(x, y)) +
    geom_point(aes(size = share), shape = 21, fill = "#9ecae1", colour = "#2b6cb0", alpha = 0.7) +
    geom_text(aes(label = topic), size = 3.2, fontface = "bold") +
    geom_text(aes(label = sub("^\\d+: ", "", lab)), size = 2.4, vjust = 2.6, colour = "grey30") +
    scale_size_area(max_size = 20, labels = scales::percent, name = "share of\ndocuments") +
    scale_x_continuous(expand = expansion(mult = 0.15)) + scale_y_continuous(expand = expansion(mult = 0.15)) +
    labs(x = "dimension 1", y = "dimension 2", title = paste0(name, ": intertopic distance map"),
         subtitle = paste0("Topics placed by how different their word distributions are (Jensen-Shannon distance over ",
                           basis, "): close = similar.\nCircle size: share of documents (each counted under its most likely topic).")) +
    theme_minimal(10) + theme(plot.title = element_text(face = "bold"), panel.grid = element_blank(),
                              axis.text = element_blank(), panel.border = element_rect(fill = NA, colour = "grey80"))
  save(p, "topic_map.png", 10, 8)

  # ---- topic shares (most likely topic, as BERTopic's one topic per text) by subreddit and by period
  share_plot <- function(col, file) {
    s <- docs |> count(.data[[col]], topic) |> group_by(.data[[col]]) |> mutate(share = n / sum(n)) |> ungroup() |>
      complete(.data[[col]], topic = seq_len(k), fill = list(n = 0, share = 0))
    if (col == "period") {
      ord <- docs |> group_by(period) |> summarise(m = min(month), .groups = "drop") |> arrange(m) |> pull(period)
      s[[col]] <- factor(s[[col]], levels = ord)
    }
    ncol_ <- length(unique(s[[col]]))
    p <- ggplot(s, aes(.data[[col]], topic, fill = share)) + geom_tile() +
      geom_text(aes(label = ifelse(share >= 0.01, sprintf("%.0f%%", 100 * share), ""), colour = share > 0.15), size = 2) +
      scale_colour_manual(values = c(`TRUE` = "white", `FALSE` = "black"), guide = "none") +
      scale_fill_gradient(low = "#f7fbff", high = "#08306b", labels = scales::percent, name = "share of the\ncolumn's texts") +
      scale_y_reverse(breaks = seq_len(k), labels = tlab, expand = c(0, 0)) +
      scale_x_discrete(expand = c(0, 0)) +
      labs(x = NULL, y = NULL, title = paste0(name, ": topic shares by ", col),
           subtitle = "Each text counted under its most likely topic") +
      theme_minimal(9) + theme(panel.grid = element_blank(), axis.text.x = element_text(angle = 30, hjust = 1),
                               axis.text.y = element_text(size = 7))
    save(p, file, 1.1 * ncol_ + 5, 0.32 * k + 1.8)
  }
  share_plot("subreddit", "shares.png")
  share_plot("period", "shares_by_period.png")

  # ---- overlap with BERTopic
  cp <- file.path(dir, "compare_bertopic.csv")
  if (file.exists(cp)) {
    cmp <- read_csv(cp, show_col_types = FALSE)
    ag <- info$agreement_with_bertopic
    p <- ggplot(cmp, aes(factor(bertopic), lda, fill = share_of_lda_topic)) + geom_tile() +
      geom_text(aes(label = ifelse(share_of_lda_topic >= 0.05, sprintf("%.0f%%", 100 * share_of_lda_topic), ""),
                    colour = share_of_lda_topic > 0.4), size = 2) +
      scale_colour_manual(values = c(`TRUE` = "white", `FALSE` = "black"), guide = "none") +
      scale_fill_gradient(low = "#f7fbff", high = "#08306b", labels = scales::percent, name = "share of the\nLDA topic") +
      scale_y_reverse(breaks = seq_len(k), labels = tlab, expand = c(0, 0)) +
      labs(x = "BERTopic topic", y = NULL, title = paste0(name, ": where each LDA topic's documents fall in BERTopic"),
           subtitle = if (!is.null(ag$ari)) sprintf("Same %s documents. ARI %.2f, NMI %.2f (0 = no agreement, 1 = identical)",
                                                    format(ag$documents_compared, big.mark = ","), ag$ari, ag$nmi) else NULL) +
      theme_minimal(9) + theme(panel.grid = element_blank(), axis.text.y = element_text(size = 7))
    save(p, "compare_bertopic.png", 0.35 * length(unique(cmp$bertopic)) + 5, 0.32 * k + 1.8)
  }

  # ---- copy to outputs/lda (charts and shared_terms.csv; word clouds too)
  latest_name <- basename(dir)
  run_name <- if (!is.null(info$run)) info$run else latest_name
  if (grepl("^\\d{8}_\\d{6}_", latest_name)) latest_name <- sub("^\\d{8}_\\d{6}_", "", latest_name)
  for (dest in unique(c(file.path(cfg$work_root, "lda", "latest", latest_name),
                        file.path(outputs_root, "lda", "runs", run_name), file.path(outputs_root, "lda", "latest", latest_name)))) {
    if (normalizePath(dest, mustWork = FALSE) == normalizePath(dir, mustWork = FALSE)) next
    dir.create(file.path(dest, "wordclouds"), recursive = TRUE, showWarnings = FALSE)
    ok <- suppressWarnings(file.copy(file.path(dir, made), dest, overwrite = TRUE))
    wc <- list.files(file.path(dir, "wordclouds"), full.names = TRUE)
    if (length(wc)) file.copy(wc, file.path(dest, "wordclouds"), overwrite = TRUE)
    if (!all(ok)) cat("  Not updated (open elsewhere?):", file.path(dest, made[!ok]), "\n")
  }
  cat(sprintf("Charts: %s\n  in %s and %s\n", paste(made, collapse = ", "), dir, file.path(outputs_root, "lda")))
})
