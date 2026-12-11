# Project progress to 1 December 2026

COMM 5500 Introduction to Computational Social Science Research: final paper.

This document records where the project stood when work moved into this repository: the research question, the
data, the key decisions, the scripts that already exist, and how Claude (Anthropic's AI assistant) was used to
build them. It is written to be shared with the instructor alongside the code and the chat log of the work
done from 1 December onwards.

Sources for this summary: the commit histories of
[`reddit-data-pipeline`](https://github.com/ramirza1/reddit-data-pipeline) and
[`reddit-ai-politicization`](https://github.com/ramirza1/reddit-ai-politicization), their READMEs and docs, and the
project notes and conversations listed in [section 8](#8-how-ai-was-used-up-to-1-december). Where a conversation
summary and the commit history disagree, the commit history is the record.

---

## 1. Research question and design

**RQs** (revised 4 Dec):
1. What topics are discussed on Reddit in relation to AI, and how do they emerge and change over time and across
   communities?
2. What emotions are expressed in these discussions, and towards whom (AI itself, AI companies, pro- or anti-AI
   users and so on)?

The paper is carved out of a larger project on AI discourse on Reddit (how discussion of AI spreads across
communities and whether it becomes politicized). For this class, the paper uses three distinct text-analysis
methods on the same filtered dataset, with descriptive statistics as context. **Revised 4 Dec** (the 1 Dec version
had the keyword analysis as analysis 1 and TopicGPT as analysis 3):

| | Method | Status at 5 Dec |
|---|---|---|
| Context | **Descriptive statistics:** volumes, AI share of discussion by community type and over time | Done (150-subreddit run, 24 Nov). Not counted as one of the three analyses |
| Validation | **Keyword analysis:** each AI match classified by keyword kind and by which of 15 issues it mentions; now used to validate the topic model rather than as an analysis | Done; mapping to be reviewed |
| Analysis 1 | **Embedding-based topic model** (BERTopic architecture: sentence embeddings, UMAP, k-means, c-TF-IDF labels), by year and community, with **LDA** (in R) as a robustness check | First pass done (20 Nov); `02_topics.py` and `03_lda.R` ready, first runs 5 Dec |
| Analysis 2 | **LLM topic classification**, TopicGPT-style (Pham et al. 2023): topics assigned to a stratified sample, with the model free to propose new ones | Not started |
| Analysis 3 | **LLM emotion classification:** discrete emotion(s), the target of each, valence and arousal, on the same sample and in the same pass | Not started |

The sequence moves from topics discovered from the texts (analysis 1) to an LLM's topic classification checked
against hand coding (analysis 2), then adds emotion with a target (analysis 3). Without the target, sentiment
misleads: a negative comment in a pro-AI community may be aimed at AI's critics, not at AI.

**Starting point.** This paper takes the **filtered AI dataset** as given. The keyword filter that defines it was
validated by precision and recall checks (section 5). Work here starts from the filter's outputs: the AI working
set of matched texts and the count tables.

---

## 2. Data

### Sources
- **Watchful1's per-subreddit torrent** (Academic Torrents, 2005-06 to 2025-12): full history for each planned
  subreddit, downloaded selectively with qBittorrent.
- **Arctic Shift monthly whole-Reddit dumps** (2026-01 to 2026-10): each study subreddit cut out of the monthly
  files.
- **Arctic Shift API**: pilot and fallback only (r/changemyview 2026, a few subreddits missing from the torrent).

Citations: Watchful1 (2026), *Subreddit comments/submissions 2005-06 to 2025-12* [Data set], Academic Torrents;
RaiderBDev (2026), *Reddit comments/submissions 2026-MM* [Data set], Academic Torrents; Arctic Shift,
https://github.com/ArthurHeitmann/arctic_shift.

### Pipeline (`reddit-data-pipeline`)
Raw `.zst` files sit untouched on an 8 TB external drive (`E:\RedditArchive`). Each subreddit is converted to
Parquet (`derived/<subreddit>/<kind>/year=YYYY/`), with no double counting between the torrent, the monthly
extracts and the API. Every download is checked for completeness, readability and gaps, and comment counts are
compared with Reddit's own `num_comments` per thread. Every run is logged in `docs/action_log.md`. No Reddit data
goes to GitHub.

### Study window and subreddits
- **Window:** November 2021 to October 2026. November 2021 to November 2022 is the baseline year before ChatGPT's
  release (30 Nov 2022). November 2026 (the midterms) is due in mid-December.
- **150 subreddits** in the latest run (24 Nov), in 11 categories: AI communities (42), State and local (58: one
  per state and DC, plus 7 city and regional ones), Work and creative (17), Environment (9), Tech (6), Politics:
  general (4), partisan (5), ideological (5), Cross-partisan Q&A (3), Mental health (1), and r/AskReddit as a
  general comparator. Selection rules, with the subreddits considered and left out, are in
  `reddit-ai-politicization/docs/subreddit_selection.md`.
- **Volume:** 25.9M posts and 558.5M comments; **1.84M AI-matched posts and 12.59M AI-matched comments**.
- The AI working set (the text of every AI-matched or data-centre post and comment, about 12M at the 62-subreddit
  stage and larger now) lives on the laptop outside OneDrive, with no usernames.

---

## 3. Key decisions so far

| Date | Decision | Why |
|---|---|---|
| 3 Nov | Keep full raw archives on an external drive; Parquet for analysis; nothing but code on GitHub | Reddit's API closes to the public in early 2027 and Arctic Shift may stop updating; data terms forbid redistribution |
| 16 Nov | Window Nov 2021 to Oct 2026, with a one-year pre-ChatGPT baseline | A before-and-after comparison around ChatGPT's release |
| 16 Nov | Flag AI at two levels: **thread** (a post that matches makes its thread an AI thread) and **comment** (comments whose own text matches, including in non-AI threads) | Comment-level matches in non-AI threads capture AI coming up inside other conversations |
| 16-17 Nov | Keyword dictionary built from Koskie, Miller and Hall (2026) and Pessianzadeh et al. (2026), plus terms found in recall checks. Rules: *counts alone*; *needs context word* for ambiguous names (Claude, Gemini, Grok...: only with model, chatbot, prompt, assistant, generat-, hallucinat-, image); *separate measure* for data centres | Ambiguous product names would otherwise match people, star signs and so on; data centres are often discussed without AI |
| 17 Nov | Lower-case "ai" counts (word boundaries); added clanker, prompter, agentic, A.I., AI compounds (antiai, aibros); slop needs a context word; people's names (Musk, Zuckerberg, Nadella, Huang, Kurzweil) and "automation" left out as triggers | Results of the three hand-coded precision and recall rounds |
| 16 Nov | Moderator-removed content kept and flagged; author-deleted text dropped (rows kept with text blanked) | Honours deletions per Reddit's data terms while keeping reply trees and counts intact |
| 18 Nov | Each AI match gets one **primary keyword kind**, the most specific it matched (company/person > model/product > harm/issue > slang > technique > general) | Gives an additive breakdown that sums to the AI totals |
| 18 Nov | Issue list v2 then v2.1: 20 broad terms tightened; bare "Replika" dropped | Hand check of the first issue sample showed broad terms catching general tech talk |
| 19 Nov | Embedding-based topic model as the main model, LDA/STM as robustness, TopicGPT later | Reddit comments are short, which suits embeddings and hurts bag-of-words models (methods note) |
| 19 Nov | Topic model reads only the **discovery half** of texts (fixed hash of each id) | Keeps the other half untouched for later measurement (discover-then-measure, Egami et al. 2022) |
| 19 Nov | k-means rather than HDBSCAN; k capped at 15; outputs for two candidate k | Every text gets a topic and shares add to 100; 25 topics (the scores' preference) were too fine to read and name |
| 19 Nov | Local embedding model (`all-mpnet-base-v2`; MiniLM to iterate); no OpenAI embeddings | Texts stay on the laptop; free and reproducible |
| 23 Nov | Subreddit list expanded to 151 with written rules per category; all 50 states and DC rather than data-centre states | Choosing states by data-centre talk selects on the outcome |
| 24 Nov | Filter v2: AutoModerator and accounts ending in "bot" left out of every count; repeated templates removed (`01b`) | AutoModerator replies inflated AI counts (e.g. r/ChatGPT) |
| 24 Nov | `series_start` for subreddits whose names predate the AI product: r/Bard (Feb 2023), r/grok (Nov 2023), r/accelerate (Jun 2024), r/AIBubble (Nov 2025) | Earlier activity in those subreddits is about something else |
| 24 Nov | r/mentalhealth kept in the data but left out of figures | Its rules ban AI talk, so its near-zero AI share reflects moderation |
| 24 Nov | Class paper: three analyses (keywords, embedding topics + LDA, TopicGPT); descriptives as context | Advisor feedback: a descriptive topic paper; one method family per analysis |
| 1 Dec | New repo for this paper. Whether each script is copied (with a provenance note) or rewritten is **decided per script** as it is brought over | Keeps this repo to what the paper needs |
| 1 Dec | **TopicGPT runs on a local open model**, chosen by trying a few candidates on a small sample; texts pseudonymized (no usernames, u/ mentions replaced) | Keeps Reddit text on the laptop, as the data plan requires; the ethics of LLMs on social media text to be raised with the instructor |
| 1 Dec | **LDA in R** for the robustness check, adapting the approach from the class assignments | Familiar from the course; LDA rather than STM |
| 1 Dec | Precision and recall on the 89 subreddits added on 23 Nov to be done as part of this paper's validation | The original hand check covered the first 62 |
| 4 Dec | **Keyword analysis becomes a validation exercise** for the topic model; **emotion classification added** as analysis 3 | Advisor feedback asked for topics and sentiment; the keyword issues impose categories defined in advance, so they serve better as a check on inductive topics |
| 4 Dec | **Hosted LLM through an API rather than a local model** (reverses the 1 Dec decision) | Texts are pseudonymized; LLM classification of social media text is common practice; under OpenAI's, Anthropic's and Google's API terms (paid tiers), inputs are not used for training and are kept only for abuse monitoring (about 30 days; 55 for Gemini) |
| 4 Dec | **Stratified sample of about 1,000 AI-matched items per subreddit** (about 149k) for LLM coding | Shares by community and period are what the RQs need, and a sample estimates them well at a fraction of the cost |
| 4 Dec | **Hand coding** of topics, discrete emotions and targets (not valence or arousal) forms the gold standard. Emotions: anger, disgust, fear (negative, high arousal); sadness, disappointment (negative, low arousal); joy, excitement (positive, high arousal); optimism, relief (positive, lower arousal). Targets emerge from the coding | Discrete emotions are easier to code and validate by hand than valence and arousal scores; each maps onto a quadrant of the circumplex, which checks the LLM's valence and arousal |
| 4 Dec | **Model selection:** candidate models code the same 100 hand-coded items on all five measures; the best-agreeing, cost-effective model is chosen | The task needs careful reading of language and context but is well bounded |
| 4 Dec | **Coding prompt (codebook v1)** settled: 26 topics (functional vs commentary topics; AI capabilities and AGI split; education, privacy, health, military added), targets including foreign countries, valence and one emotion per text, both directed at the target(s), arousal for the text, two flags; six worked examples. Saved as `docs/LLM_Prompt_initial_pre_TopicGPT.md` | Worked through on hand-coded examples; emotion and valence toward the target keep the circumplex check consistent |
| 4 Dec | **Keyword categories v3** (`config/issues.csv`): 23 categories mapped to the codebook topics (`llm_topics` column); the block copied from the AI filter dictionary replaced (circular); anti-AI slurs a category of their own; every pattern tested | The keyword analysis now validates the topics, so its categories must line up with them; precision on the topic still matters inside AI-related texts |
| 4 Dec | Keyword counts rewritten in R (`01_issue_counts.R`), identical to the Python version; whole AI communities tagged by default | Easier to read and interpret; every text in an AI community is about AI |
| 5 Dec | **BERTopic** script copied as `02_topics.py`; it saves the drawn sample (cleaned, lemmatized, tokenized) so the **LDA** (`03_lda.R`: Gibbs, k = 15, alpha = 5 / k) models the same documents and words | Both models must see the same data for the robustness check |
| 5 Dec | **The LLM sample comes from the measurement half**, drawn fresh by `config/allocation.csv` (two tiers: 17 focal subreddits by period or quarter, posts and comments apart; the rest of each category). Same rules as the topic model (cleaning, 20 words, bots, duplicates, series start). Hand-coded sets (100, 150, hold-out) are drawn from it. BERTopic topics are assigned to the sampled texts by nearest topic centre for item-level comparison | Discover-then-measure: the codebook grew out of topics found on the discovery half, so it is measured on texts the topic model never saw. The halves are fixed by a hash of each id, so they cannot overlap |
| 5 Dec | **Model selection, Pareto-style:** candidate models code the development set; choose the cheapest with acceptable agreement (about 60-70%, metric to fix), with the most expensive models as a ceiling. Costs in `docs/LLM selection table.xlsx` | Selection costs a few dollars for all models; the full run is $57 to $1,200 depending on the model |
| 6 Dec | **Round 1 hand coding done** (150 texts, codebook v1). Human band labels: valence very negative to very positive; arousal very low, low, moderate, high, very high | Plain labels for the coder; the models' numbers are still compared in the same five bands |
| 6 Dec | **Codebook v2** from the round 1 revisions (`docs/LLM_Prompt_v2_changes.md`): 25 topics (using chatbots merged into working with AI; coding widened to building AI agents; AI and social media; creative media), 14 targets (businesses and employers that are not AI companies; data centres; the economic system); incidental AI references count as relevant; in AI subreddits an AI debate theme is enough; arousal rated apart from the emotion. v1 files kept | Hand coding showed overlapping topics (chatbots vs working with AI, slop vs social media), missing targets and unclear relevance rules |
| 6 Dec | **Model selection, round 1** (codebook v1; 150 hand-coded texts, 137 about AI; 9 models x 3 runs; score = mean of topic micro-F1, target micro-F1 and emotion macro-F1). Four models reach 0.60: gpt-6.1-sol 0.647, claude-sonnet-5-5 0.621, gemini-3.1-flash-lite 0.608, gpt-6.1-terra 0.602. Cheapest above the threshold: **gemini-3.1-flash-lite**, about $126 for the full run at batch prices (`outputs/model_selection/20261206_021348`). gemini-2.5-flash-lite left out (retired) | The rule set on 5 Dec: the cheapest model with acceptable agreement, the dearest models as a ceiling |
| 6 Dec | **Round 2** (`06_model_selection_round_2.R`): the same models and texts with codebook v2 against the revised hand codes, **with and without reasoning fields**; the full run is chosen on the no-reasoning variant, the one it sends | The full run leaves out reasoning to save output tokens, so the model must be judged as it will be used. Caveat: the codebook was revised on these 150 texts, so round 2 agreement is optimistic; a fresh hold-out set coded with v2 gives the figure to report |
| 6 Dec | **Full run** (`07_full_classification.R`): the cap-1,000 allocation (158,348 texts) from the measurement half, coded once by the chosen model through the providers' **batch APIs** (half price), Gemini through its native batch API (the OpenAI-compatible batch endpoint does not take JSON-schema outputs); a 100-text pilot must be 95% valid before the rest is sent | Cost and scale: one pass at batch prices; the pilot catches a malformed request before it costs the whole run |
| 6 Dec | **Combined sampling design** for the analysis (`full_run_data.R`): focal subreddits by their focal cells, the rest of each category by its category cells; a target listed twice in a text gets its mean valence | Category cells under-drew their focal subreddits (no text drawn twice), so category-level estimates need one frame in which each text has one stratum |
| 6 Dec | **Series starts** corrected to match `reddit-ai-politicization`: r/antiai from March 2025, r/accelerate from January 2025; earlier texts and focal cells out of the analysis | The communities did not exist as studied before then |
| 6 Dec | **Results figures revised** after the first full look: colours as the descriptive figures, valence coloured by side of 0, fixed or shared axes, captions saying when intervals are drawn and that codes come from LLM classification; scatterplots zoomed to the data | Readability and consistency across the paper's figures |
| 7 Dec | **Submission packet** (`submission/`): three runnable R scripts (issue counts, LDA, LLM classification) on sample data with the full runs' outputs, a data-cutting script, and an AI-use log | The course asks for runnable code per analysis, the data or a sample, and full disclosure of AI use |

---

## 4. Existing scripts

### `reddit-data-pipeline` (data collection; not migrated, cited as the data source)

| Script | Does |
|---|---|
| `00_setup_folders.py` | Creates the drive layout |
| `01_torrent_file_sizes.py` | Sizes of the planned subreddits inside a `.torrent` |
| `02_download_arcticshift_api.py` | Month-by-month API download, resumable, rate-limit aware |
| `03_extract_monthly_dumps.py` | Cuts planned subreddits out of whole-Reddit monthly dumps |
| `04_check_data.py` | Rows per month by source, gaps, deletions, thread coverage |
| `05_convert_to_parquet.py` | One Parquet dataset per subreddit and kind, no double counting |
| `06_build_manifest.py` | Every raw file with size and SHA-256 |
| `07_inventory_raw.py` | Torrent downloads complete, readable, in the plan |
| `08_check_thread_counts.py` | Archived comments vs Reddit's `num_comments` (collection check) |
| `09_check_removed_comments.py` | Readability of removed comments by year |
| `10_status.py` | Read-only status of every stage and free space |
| `11_subreddit_metadata.py` | Subscribers, creation date and counts per planned subreddit |
| `12_check_new_subreddits.py` | Checks new subreddits' files and 2026 extracts before Parquet |

### `reddit-ai-politicization` (analysis; candidates for this repo)

| Script | Does | Role in this paper | Runs on |
|---|---|---|---|
| `common.py` | Shared helpers: paths, subreddit and keyword lists, regex matching, bot detection | Needed by any script brought over | - |
| `01_ai_filter.py` | AI flags for every post and comment (thread and comment level; data centres separate; bots out); monthly counts; precision and recall samples | **Defines the dataset.** Not rerun here; its outputs are the starting point | Drive, hours |
| `01b_bot_texts.py` | Finds bot and template texts among AI matches; adjusted counts | Dataset cleaning (already applied) | Laptop, minutes |
| `05_ai_texts.py` | The AI working set: text of every matched post and comment, no usernames | **Input to analyses 1-3** (already built) | Drive once |
| `04_term_counts.py` | Counts per keyword and keyword kind, per subreddit-month; primary kind per AI match | **Analysis 1** (keyword kinds) | Laptop, minutes |
| `06_issue_counts.py` | Which of 15 issues each AI match also mentions; hand-check sample | **Analysis 1** (issues) | Laptop, minutes |
| `07_figures.R` | 39 memo figures (F1-F9) from the count tables | **Descriptives**: a subset only | Laptop, seconds |
| `09_topics.py` | Embedding topic discovery: k sweep, labels, examples, shares, word clouds, draft codebook, HDBSCAN check | **Analysis 2** | Laptop, CPU, hours |
| `09b_preview_wordclouds.py` | Quick word-cloud preview from a finished run | Analysis 2 helper | Laptop, seconds |
| `tests/run_tests.py` | Tests on small fake data | Adapted for whatever is brought over | - |

Config: `keywords.csv` (74 terms, 68 included; kinds: general, technique, model/product, company/person,
harm/issue, slang, infrastructure), `issues.csv` (15 issues, 76 regex terms, v2.1), `subreddits.csv` (181
considered, 151 included). Methods notes: `docs/methods_topic_model.md`, `docs/data_plan.md`,
`docs/subreddit_selection.md`.

---

## 5. Validation done so far

| Step | Check | Result |
|---|---|---|
| Data collection | Comment counts vs Reddit's own `num_comments` (r/changemyview pilot); gap and completeness checks; inventory of every torrent file and 2026 extract | Pilot coverage 1.02-1.04 archived comments per reported comment (2023-26), i.e. complete; known gaps in section 7 |
| Keyword filter | Three hand-coded rounds (17 Nov): precision samples of matches by category, plus strata for new terms and lower-case "ai"; recall samples of unmatched posts in AI communities | About 97% precision (30/31 in round 1); recall gaps fixed by adding terms and rules (section 3) |
| Bot removal | Flagged bot and template texts read by hand (`bot_templates.csv`); counts before and after | About 790k bot or template AI texts at the 62-subreddit stage (588k in r/ChatGPT); AI counts move 3% or less under filter v2 |
| Issue lists | Hand-coded sample of 15 texts per issue; broad terms tightened (v1 → v2 → v2.1) | Directions unchanged; levels fell 1-5 points for jobs, data centres and economy. Coding of the v2.1 sample in progress |
| Topic model | Examples read per topic; k sweep with silhouette, NPMI coherence, diversity and seed stability | First pass labelled for the 20 Nov advisor deck. LDA comparison built (`03_lda.R`, same documents and words; ARI and NMI); intrusion tests not yet done |
| LLM codebook (topics, targets, emotions) | Topics and targets developed by iterative coding, informed by the topic models and the keyword categories, rather than generated by TopicGPT as first planned: codebook v1 (4-5 Dec), hand coding of 150 texts, revision to v2 (6 Dec, `docs/LLM_Prompt_v2_changes.md`) | 25 topics, 14 targets, 11 emotions; each v2 change tied to the texts that prompted it |
| Model selection | Gold standard: 150 hand-coded texts (one coder). Round 1 (v1) and round 2 (v2, with and without reasoning), 9 models x 3 runs; per-dimension agreement, run-to-run consistency, cost | Round 2 without reasoning: claude-haiku-5-5 0.621 (runs 0.611-0.638), gpt-6-luna 0.603, ceiling gpt-6.1-sol 0.685. Chosen: claude-haiku-5-5, about $111 for the full run. Upper bound: the codebook was revised on these texts |

### Validation still to do (6 Dec)

Before submission:
1. **Topic model vs LDA:** run `03_lda.R` on the BERTopic sample; report ARI and NMI and match topics by top words
   and shared documents.
2. **r/antiai flairs:** post flairs as an outside label for the topics (BERTopic and LLM topics): which topics each
   flair's posts get. The flair data has to be brought over from the main project folder.
3. **Keyword categories vs LLM topics:** on the full-run texts, agreement between each keyword category
   (`config/issues.csv`, its `llm_topics` mapping) and the LLM topics it maps to (precision and recall each way).
4. **Code check:** read through every script, run every test, and rerun the pipeline end to end before submitting.

Planned (likely after submission):
5. **Intrusion tests** for the topic models: need outside coders.
6. **A second gold-standard coder** for inter-coder reliability on the 150 texts (`04_hand_sample.R --blank-from`
   makes the blank sheet), and a fresh hold-out set coded with v2 for an unbiased agreement figure.
7. **External emotion benchmarks:** GoEmotions (discrete emotions, mapped to the 11 codes) and PERT-EmoPair
   (`edsi-umd/PERT-EmoPair` on Hugging Face: valence, arousal and dominance) against the LLM's emotion, valence and
   arousal. Time-intensive on the full run; possible before submission on the 150 hand-coded texts and a random
   subsample of the full run.

### Limitations (collected 6 Dec, for the paper)

Gathered from the work so far, each with where its numbers come from. Data limitations are in section 7.

**Measurement: the LLM coding**
- **Moderate agreement with the hand codes.** The chosen model (claude-haiku-5-5, no reasoning) scored 0.62 in round 2
  (runs 0.61-0.64; ceiling model 0.69). By dimension: topic micro-F1 about 0.69-0.70, target micro-F1 0.68-0.72,
  valence in the same band about 0.63-0.65, arousal in the same band about 0.50-0.53, emotion macro-F1 0.45-0.50
  (`outputs/model_selection/20261206_043348_round2_no_reasoning/metrics_by_run.csv`). Discrete emotions are the least
  reliable dimension: report them as aggregate shares, not for single texts or small groups.
- **Agreement is an upper bound.** The codebook was revised to settle disagreements on the same 150 texts later used
  to choose the model, so agreement on new texts is likely lower. No fresh hold-out set coded with v2.
- **One hand coder**, who also wrote the codebook: no inter-coder reliability yet.
- **Coded once.** The full run has one answer per text; model selection showed run-to-run variation (round 2 scores
  0.61-0.64 across three runs).
- **Rule breaks kept** (`audit.md`): 186 targets listed twice in a text (averaged), 161 emotion targets not among the
  text's targets, 41 texts about AI with neither a topic nor a proposed topic, 1 text without a valid answer.
- **Codebook gaps.** About 5% of texts about AI fit no topic (proposed topics: AI terminology and definitions,
  accusations of AI-written text, AI hardware, scams). "Other" targets the codebook missed: students, Elon Musk,
  humanity, Trump/MAGA supporters and conservatives (non-elected political actors), article authors. Subreddit
  moderation notices were not filtered out.
- **One emotion per text**, and 42% of texts about AI have none: mixed or weak emotions are not captured.
- **External benchmarks show convergent, not exact, validity** (`outputs/emotion_benchmarks/20261206_174335/`):
  - GoEmotions agrees weakly with the hand codes (kappa 0.08, accuracy 0.43) and with the LLM (kappa 0.17 on 2,000
    texts), while the LLM agrees with the hand codes at kappa 0.47-0.49. The gap reflects different label sets (28
    mapped to 11, a judgement), training on short comments, and truncation at 512 tokens, as well as quality.
  - PERT-EmoPair correlates with the LLM (Spearman 0.64 valence, 0.69 arousal; 0.60 for valence toward AI technology)
    and with the hand codes (0.68 valence, 0.55 arousal). The LLM agrees with the hand codes more closely than
    PERT-EmoPair does (0.77 valence, 0.65 arousal).

**Sampling and weighting**
- **Measurement half only.** Texts are split by a hash of their id; the topic models used the other half.
- **Texts of 20 words or more.** Shorter texts (many link posts) were excluded, while the weights use each cell's N
  of all AI texts, so estimates describe 20+ word texts weighted as if they stood for their cell.
- **The keyword filter** outside AI communities: 95% of matched texts were about AI (87% before ChatGPT, 97% in 2026;
  `audit.md` section 3; about 97% in the 17 Nov hand checks). Recall is not measured on this sample.
- **Category cells drew keyword matches only, AI communities included**, while the AI communities' N counts every
  text. AI communities outside the five focal ones are represented by their keyword-matched texts (99% about AI, vs
  78-93% in the focal AI subreddits taken whole).
- **No text drawn twice.** Focal subreddits were under-represented in their category cells (Politics: partisan drew
  44% of its allocation; 91% of its N is r/Conservative and r/democrats). The analysis uses a combined design
  (focal subreddits by their focal cells, the rest of each category by its category cells; `scripts/full_run_data.R`),
  which assumes the allocation's focal and category N are counted alike.
- **Short cells.** 106 of 264 cells drew fewer texts than allocated (7,440 texts short), mostly small cells where every
  eligible text was taken; a few focal quarter cells drew none (about 15 population texts unrepresented).
- **Series starts.** r/antiai is analysed from March 2025 and r/accelerate from January 2025, when the communities
  began; a few earlier stray items, and the focal cells before those dates, are left out (`config/subreddits.csv`).
- **"All communities" is mostly AI communities**, which hold about three quarters of AI texts; "outside AI
  communities" is reported alongside.
- **Intervals** are design-based (strata of the combined design, no finite-population correction) and leave out
  classification error.

**Design and practice**
- **Hosted model.** Texts were sent to a commercial API (Anthropic) under its data-retention terms, a choice made on
  4 Dec over a local model (decision log).
- **Validation not yet done:** intrusion tests, a second coder, the r/antiai flair check, the LDA comparison and the
  keyword-category check (see the validation plan above).

---

## 6. Plan for this repository (updated 4 Dec)

Script migration happens **one script at a time, on the user's lead**, each with a sense check before it is
used. Likely order:

1. **Descriptives:** the subset of `07_figures.R` figures the paper needs (to choose).
2. **Analysis 1:** `04_term_counts.py` and `06_issue_counts.py`, then a full check of the keyword-to-kind and
   issue-to-term mappings: is each term in the right kind and issue, and what does a hand-coded sample say about
   each issue's precision?
3. **Analysis 2:** `09_topics.py` (topics by year, which subsets of subreddits), then an **LDA robustness check**
   (new, in R) on the same samples, compared topic by topic. Intrusion tests if time allows; otherwise listed as an
   extension.
4. **Analyses 2 and 3:** hand-code a development set; write and review the coding prompt; run candidate models on
   100 hand-coded items and choose one; check valence and arousal against the hand-coded emotions (circumplex
   quadrants) and external benchmarks; a second round of hand coding to finalise the topic, emotion and target
   lists and the prompt, keeping a clean hold-out; then the full sample of about 149k. Detail in the project's
   planning notes (`topic-paper-scope.md`, `valence-arousal-approach.md`).

### Open questions
- **Which hosted model, at what cost.** Candidate models, prices and data terms in a table before the 100-item
  comparison.
- **Sampling within subreddits.** 1,000 items per subreddit spread over five years is about 200 a year, which
  gives shares to within about ±7 points per subreddit-year; some small subreddits have fewer than 1,000 AI-matched
  items in total.
- **Sample sizes in `09_topics.py`.** The methods note says up to 5,000 texts per subreddit-period cell
  (per-subreddit models) and 1,500 (pooled); the script's defaults are 2,000 and 1,000. Settle when the script is
  brought over.
- **Which subreddits to model.** The first pass used 12 study subreddits from the 62-subreddit data. Candidates
  now: the same 12 (comparable with the deck), a partisan model (r/Conservative, r/Republican, r/democrats), or
  a wider set from the 150.

---

## 7. Known data issues

- **r/AntiConsumption** (largest Environment subreddit) has posts but no comments in Aug-Dec 2023, Sep-Dec 2025 and
  Jul-Oct 2026, which causes a dip in Environment's series. Single zero-comment months: r/AIJobs, r/HuggingFace,
  r/MistralAI, r/accelerate, r/aislop. r/ChatGPTCoding has a gap in Jul 2026.
- **Collector change** from Pushshift to Arctic Shift in 2023, with a visible break around June 2023.
- **Small subreddits** (r/progressive, r/ExtinctionRebellion, r/Liberal, r/NeutralPolitics and others) are too small
  for monthly shares.
- **Selection:** the AI subreddits were chosen in 2025-26, partly because they are large now, and several did not
  exist before late 2022. Growth of AI communities as a category is partly built in.
- **Shrinking denominators:** political and debate subreddits lost 21-75% of their volume between Sep 2025 and
  Sep 2026, so counts are reported alongside shares.
- **Lower-case "ai"** adds a few false matches (typos for "I", Ai Weiwei).

---

## 8. How AI was used up to 1 December

The work was built over many conversations with Claude (claude.ai and Claude Code) between 3 and 24 November,
most of them in one long conversation ("Reddit data pipeline setup") that was compacted several times and also
covers parts of the larger project not used in this paper. The index below covers the parts relevant to this
paper and is checked against the two repositories' commit histories.

**Division of labour.** Claude drafted most of the code (pipeline scripts, the keyword filter, bot removal, keyword
and issue counts, figures, topic model) and the methods and planning notes, from the user's specifications.
The user designed the study and the data plan, chose the subreddits and the window, ran every script on the
real data, hand-coded the precision, recall and issue samples, iterated on the keyword dictionary and issue
lists, checked outputs against the data, wrote the memo and slides, and made the analytic decisions in section 3.
Claude had no access to the data on the drive: it worked from the outputs, counts and samples the user shared.

| Date | Conversation | What was produced | Who did what |
|---|---|---|---|
| 3-4 Nov | Reddit data pipeline setup | `reddit-data-pipeline`: scripts 00-08, data plan, r/changemyview pilot | Claude drafted scripts and plan; user downloaded the data (qBittorrent, API), ran the checks, chose sources |
| 8-15 Nov | Reddit data pipeline setup | Drive setup, recovery of downloads after a qBittorrent fault, scripts 09-10, overnight extraction and Parquet runs | Claude fixed and extended scripts; user ran and logged every step |
| 16 Nov | Reddit data pipeline setup | `reddit-ai-politicization`: data plan; draft subreddit and keyword lists | Claude drafted lists from Pessianzadeh et al. and Koskie et al.; user reviewed and edited them |
| 17 Nov | Reddit data pipeline setup | `01_ai_filter.py`; three dictionary iterations | Claude wrote the filter and revisions; user hand-coded three rounds of precision and recall samples and decided term changes |
| 18 Nov | Reddit data pipeline setup | `04_term_counts.py`, `05_ai_texts.py`, `06_issue_counts.py`; issue list v1 to v2.1; first findings | Claude drafted scripts and issue lists; user checked samples and wrote the initial memo |
| 19 Nov | Reddit data pipeline setup; Topic modeling methods comparison | `01b_bot_texts.py`, `07_figures.R`, `09_topics.py`, methods note; comparison of LDA, BERTopic and TopicGPT | Claude drafted scripts and notes; user ran the topic model and figures and chose k and labels |
| 20 Nov | Reddit data pipeline setup | Advisor deck with first topic results | User built the deck; Claude outlined it and reviewed |
| 23-24 Nov | Reddit data pipeline setup; Reddit ML and AI subreddits (finding Reddit's category rankings, used in the selection rules) | Subreddit expansion to 151 with selection rules; filter v2; 150-subreddit run; figure updates; `--periods years` | Claude drafted rules and code; user made the selection decisions and ran everything |
| 24 Nov | Text analysis class requirements | The three-analysis plan for this paper and the approach to documenting AI use | User set the RQ and sequence; Claude refined the email to the instructor |
| 1 Dec | This conversation | This repository's infrastructure and this document | Claude drafted from the repositories and past conversations; user reviewed |

From 1 December, the full chat log of the work in this repository is kept separately and submitted with the
paper.

---

## References

- Egami, N. et al. (2022) 'How to make causal inferences using texts', *Science Advances*, 8(42).
- Grootendorst, M. (2022) 'BERTopic: Neural topic modeling with a class-based TF-IDF procedure', arXiv:2203.05794.
- Koskie, Miller and Hall (2026): source of the core AI keywords (full reference to add).
- Pessianzadeh, A. et al. (2026) 'In Generative AI We (Dis)Trust? Computational Analysis of Trust and Distrust in
  Reddit Discussions', *TACL*, 14, pp. 1612-1638.
- Pham, C.M. et al. (2023) 'TopicGPT: A prompt-based topic modeling framework', arXiv:2311.01449.
- Full methods references for the topic model: `reddit-ai-politicization/docs/methods_topic_model.md`.
