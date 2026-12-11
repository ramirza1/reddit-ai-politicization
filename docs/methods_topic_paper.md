# Methods: the topic paper (COMM 5500)

Draft, 2 Dec 2026; rewritten 8 Dec 2026 against the class repo's scripts; updated 11 Dec 2026 after the merge
into this repo (the paper was submitted on 10 Dec). Methods for the paper "What topics are
discussed on Reddit in relation to AI, and how do they vary over time and across communities?", written so sections
can be lifted into the paper. Each script has its own section: what it does, the choices made and why, how it was
checked, and where its numbers come from. Numbers marked **[fill in]** are in the named output file and should be
copied from there, not from memory.

**One repo since 11 Dec 2026.** The paper's analyses were run in the class repo (`COMM_5500_Project-Analysis`, now
an archive of what was submitted, with its `submission/` packet and appendices). Its scripts, configs, docs and
outputs were brought here on 11 Dec, so everything below reads and writes this repo's folders (`work_root` and
`outputs_root` in `config/paths.yaml`). Class script numbers became: 02_topics.py → `09_topics.py`, 03 → `19_lda.R`,
04 → `20_hand_sample.R`, 05 → `21_model_selection.R`, 06 → `22_model_selection_round_2.R`, 07 →
`23_full_classification.R`, 08 → `24_audit_full_run.R`, 09 → `25_results.R`, 10 → `26_emotion_benchmarks.py`, 12 →
`27_spillover.R` (the networks paper). The class `01_issue_counts.R` is replaced by `06_issue_counts.py`, which gives
the same counts (section 6), and the class `11_descriptive figures.R` by `07_figures.R` (section 15). Run outputs kept
their folder names, so the paths below hold.

Related: `docs/methods_topic_model.md` (the full topic model note, with references), `docs/subreddit_selection.md`
(sample rules), `docs/data_plan.md` (storage and ethics), `docs/methods_networks_paper.md` (the other paper). The
class repo's progress log (`docs/llm/comm5500_project_progress.md`) has the dated decision log, the validation results
and the AI use index, and `docs/llm/LLM_Prompt_v2_changes.md` the codebook revisions.

---

## 1. Design

Three analyses of the same texts, moving from a researcher-defined vocabulary to topics found in the texts to an LLM
codebook checked by hand. Each step informs the next: the keyword issues and the topic models together shaped the
LLM codebook, and the LLM's topics are compared back with the keyword issues.

| | Method | Scripts |
|---|---|---|
| Data | AI filter, bot and template removal, the AI working set | `01_ai_filter.py`, `01b_bot_texts.py`, `05_ai_texts.py` |
| Context | Descriptive statistics: volume and AI share of discussion by community type and over time | `07_figures.R` (the paper: class `11_descriptive figures.R`) |
| Analysis 1 | Keyword issues: which of 23 issues each text about AI mentions | `06_issue_counts.py` (the paper: class `01_issue_counts.R`) |
| Analysis 2 | Embedding-based topic model (BERTopic architecture), with LDA as a robustness check | `09_topics.py`, `19_lda.R` |
| Analysis 3 | LLM classification of topics, targets, valence, arousal and emotion against a codebook, checked against hand coding and open-source emotion models | `20_hand_sample.R` to `26_emotion_benchmarks.py` |

**Discover, then measure** (Egami et al. 2022). Every text is assigned to a discovery half or a measurement half by a
fixed hash of its id. The topic models read only the discovery half; the hand-coded and LLM samples are drawn only
from the measurement half, so no text used to find the topics is used to measure them.

---

## 2. Data and sample

**Sources** (raw files on an external drive; nothing but code on GitHub):
- Watchful1's per-subreddit dumps (Academic Torrents), June 2005 to December 2025: full history for each subreddit.
- Arctic Shift's monthly whole-Reddit dumps, January to October 2026: each study subreddit cut out of the monthly files.
- The Arctic Shift API for a few gaps only.

The `reddit-data-pipeline` repo converts each subreddit to Parquet with no double counting between sources and checks
every download for completeness; archived comments were compared with Reddit's own `num_comments` per thread in a
pilot (1.02-1.04 archived comments per reported comment, 2023-26).

**Window:** November 2021 to October 2026. November 2021 to November 2022 is the baseline year before ChatGPT's release
(30 Nov 2022); "2026" means January to October 2026. **Periods** used in the analyses: before ChatGPT, Dec 2022-2023,
2024, 2025, 2026 (Jan-Oct).

**Communities:** 149 subreddits in 10 community types, chosen by written rules per type
(`docs/subreddit_selection.md`): AI communities 42; State and local 58 (one subreddit per state and DC, plus 7 city and
regional ones); Work and creative 17; Environment 8; Tech 6; Politics: general 4, partisan 5, ideological 5;
Cross-partisan Q&A 3; r/AskReddit as a general comparator. All 50 states were included, rather
than states chosen for data-centre activity, so the sample does not select on the outcome.

- **Series start:** subreddits count only from when they existed as the community studied: r/Bard from Feb 2023,
  r/grok from Nov 2023, r/AIBubble from Nov 2025; r/accelerate from Jan 2025 and r/antiai from Mar 2025 (set 4 Dec;
  earlier items are strays from before the communities began).
- **r/mentalhealth** was considered and is in the data, but it is left out of every text analysis, sample and figure:
  its rules ban posts about AI and chatbots, so its near-zero AI share reflects moderation, not interest. It is the 150th subreddit in
  `config/subreddits.csv`; this paper says 149 throughout and mentions it once, here. (The networks paper uses all
  150, since users' activity there counts when finding their other communities.)

**The 17 focal subreddits** of the topic models and the LLM sample: r/ChatGPT, r/ClaudeAI, r/antiai, r/aiwars,
r/accelerate (AI communities); r/technology; r/jobs, r/recruitinghell; r/LateStageCapitalism; r/politics, r/democrats,
r/Conservative; r/Virginia, r/wisconsin; r/environment, r/climate; r/AskReddit. They pair negatively and neutrally
valenced communities on the same subject (r/jobs and r/recruitinghell, r/technology and r/antiai, r/environment and
r/climate) and anti- and pro-AI communities (r/antiai and r/accelerate).

**Volume** (24 Nov run, bot accounts excluded; `outputs/ai_filter/latest/monthly_counts_adjusted.csv`):
25.9M posts and 558.5M comments; 1.84M AI-matched posts and 12.59M AI-matched comments.

**Ethics.** Public posts only; no usernames in any analysis file; text stays on the laptop and drive; only aggregates
are shown; posts are paraphrased, not quoted. Text sent to a hosted LLM is limited as set out in section 11.

---

## 3. `01_ai_filter.py` (this repo): which posts and comments are about AI

**What it does.** Flags every post and comment in the study subreddits as AI-related or not, and counts activity per
subreddit and month. Its flag files define the dataset for everything after.

**Dictionary** (`config/keywords.csv`: 74 terms considered, 68 included). Built from Koskie, Miller and Hall (2026)
and Pessianzadeh et al. (2026, Appendix A), plus terms found in recall checks. Each term has a rule and a kind:
- **Counts alone** (58 terms): e.g. AI, artificial intelligence, ChatGPT, OpenAI, Sam Altman, LLM, deepfake, clanker.
- **Needs a context word** (9 terms): names that are also ordinary words (Claude, Gemini, Grok, Copilot, Llama, slop...)
  count only if the same text contains model, chatbot, prompt, assistant, generat-, hallucinat- or image.
- **Separate measure** (1 term): data centre(s), flagged but not part of the AI flag, because before 2023 most
  data-centre talk was not about AI.
- **Kinds:** general (9), technique (7), model/product (25), company/person (20), harm/issue (2), slang (4),
  infrastructure (1).
- **Matching rules:** "AI" is case-insensitive with word boundaries (so "said" and "plain" never match and "Al" is
  not "AI"); "A.I." with or without the final stop; run-together forms (antiai, aibros, aiart) count, "antiaircraft"
  does not. People's names that are too often about other things (Elon Musk, Mark Zuckerberg, Satya Nadella, Jensen
  Huang, Ray Kurzweil) and "automation" are not triggers.

**Two levels.** A post whose title or body matches makes its thread an **AI thread**, and every comment in it is "in
an AI thread". A comment whose own text matches is an **AI comment**, including in non-AI threads; those comments
measure AI coming up inside other conversations.

**Rows left out or flagged.**
- **Bots** (filter version 2, 24 Nov): posts and comments by AutoModerator and accounts whose name ends in "bot" are
  left out of every count and flag file, and counted separately (about 7.95M comments and 27k posts in the window).
  A bot's post still makes its thread an AI thread if it matches, because people discuss it in the comments.
- **Removed** content (by moderators) is kept and flagged; text deleted by its author was blanked in the Parquet, so
  those rows stay in counts but cannot match.
- **Series start** as in section 2.

**Counts per subreddit and month:** posts, comments, AI posts and comments, comments in AI threads, AI comments
outside AI threads, data-centre mentions, removed items, distinct authors and AI-engaged authors (wrote an AI match or
commented in an AI thread), bot posts and comments.

**Validation.** Three recorded hand-checked rounds (17 Nov), after two earlier informal ones, each on a fresh sample:
- **Precision:** random AI matches per community type, plus a separate stratum for each new term and for matches on
  lower-case "ai" only, coded relevant or not. About 97% of matches were about AI (round 1: 30 of 31).
  **[fill in: per-round counts from the coded `precision_sample.csv` files]**
- **Recall:** random unmatched posts from AI communities, read for AI talk the dictionary missed.
- **Changes made from the checks:** lower-case "ai"; clanker(s), prompter(s), agentic; context words as stems;
  "slop" only with a context word; run-together AI forms; "A.I."; GAN and generative adversarial network; "prompter"
  singular only as "a prompter" (in political subreddits "the prompter" is a teleprompter).
- **A second precision check from the LLM run:** outside the AI communities, 95% of keyword-matched texts in the LLM
  sample were judged about AI (87% before ChatGPT, 97% in 2026; section 12).
- **Still to do:** hand-checked precision and recall on the 89 subreddits added on 23 Nov (the rounds above covered
  the first 62).

**Outputs:** `flags/<subreddit>_<kind>.parquet` (id, month, ai, in_ai_thread, data_centre, removed, terms; no
usernames, no text), `monthly_counts.csv`, the hand-check samples, and a run folder with the dictionary used.

---

## 4. `01b_bot_texts.py` (this repo): templates among the AI matches

**What it does.** Finds AI-matched texts that are moderator or bot templates rather than discussion, and takes them
out of the AI counts (`monthly_counts_adjusted.csv`, which the figures use) and out of every analysis sample.

**Rules:**
- **Bot wording:** "I am a bot", "this action was performed automatically", "contact the moderators of this
  subreddit" and similar.
- **Templates:** the same text, at least 12 words long, posted at least 25 times in one subreddit, after removing u/
  mentions, links, numbers and case.

**History and results.** Written on 19 Nov, before filter version 2, when bot accounts were still in the AI counts:
it then removed about 790,000 AI-matched texts at the 62-subreddit stage (588,000 in r/ChatGPT, mostly AutoModerator
replies; r/Libertarian's AI share fell from 3.7% to 1.0% because one bot posted 1,279 "clanker" comments). Since filter
version 2 leaves bot accounts out at source, 01b now catches templates posted from ordinary accounts: 61,078 AI texts
in the full run of 24 Nov (most in r/DefendingAIArt, about 14k, and r/antiwork, about 11k). Every template is listed in
`bot_templates.csv` for reading by hand. Under filter version 2, AI counts moved by 3% or less in most subreddits.

---

## 5. `05_ai_texts.py` (this repo): the AI working set

**What it does.** Collects the text of every AI-matched or data-centre post and comment from the Parquet on the drive
into one place on the laptop, with id, subreddit, month, score, thread and the filter's flags. No usernames.

**Whole AI communities** (`--whole-communities`, 4 Dec). For the five AI communities among the focal subreddits
(r/ChatGPT, r/ClaudeAI, r/antiai, r/aiwars, r/accelerate), every post and comment is kept, each with its keyword flag
(`ai`): in an AI community everything is about AI by the community's own definition, and keywords miss implicit
references ("the model", "4o"), jargon and short replies. Keyword matches in those communities: r/antiai 68% of posts
and 33% of comments, r/accelerate 61% and 27%. Every analysis script reads this set (`<work_root>/ai_texts/`) and the bot
list (`<work_root>/bots/latest/bot_ids.parquet`), so the analyses run without the drive.

---

## 6. `06_issue_counts.py`: keyword issues (analysis 1)

**What it does.** For each text about AI, records which of 23 issues it mentions, using regular-expression terms per
issue (`config/issues.csv`, list v3, 118 included terms), and counts them per subreddit and month. A text can mention several
issues, so shares do not add to 100; "(no category)" counts texts that mention none, and "(all texts)" is the total.
The paper's counts were made by the class repo's `01_issue_counts.R` (kept as `deprecated_scripts/issue_counts_comm5500.R`);
on 11 Dec its rules (scope, per-text flags, labels) were added to `06_issue_counts.py`, which now gives the same counts.

**Which texts** (`--scope`): **whole** (default): every post and comment of the five whole AI communities, keyword
matches elsewhere; **keywords**: keyword matches everywhere, as the November runs did. Bot accounts and template
texts are left out. The scope used for each subreddit is a column in every output.

**Matching.** Each issue's included terms are joined into one pattern (case-insensitive unless a term is marked
case-sensitive); an issue counts if its pattern appears anywhere in the text. Matching uses Arrow's
regular-expression engine (RE2), in both the R and the Python version, so each pattern matches exactly as it was tested.

**The 23 issues (v3):** job hunting; jobs and work (labor and automation); economy and capitalism; education; using AI
as a tool or source; coding with AI; AI companions; health and medicine; slop and low-quality content; AI art, video,
music and games; bots and social media; AI companies and models; capabilities and limits; AGI and existential risk;
AI consciousness; politicians and parties; regulation and law; data centers, energy and water; privacy and
surveillance; disability and accessibility; military and geopolitics; the pro- and anti-AI debate; anti-AI slurs.
Each issue also names the LLM topic(s) it corresponds to (`llm_topics`), for the comparison in section 16.

**Revisions.** v1 and v2 (18 Nov) and v2.1 (19 Nov) had 15 issues: about 20 broad terms tightened after reading the
first sample (plural "jobs" or job phrases only; water, energy and climate only as use, consumption, grid or climate
change; bare "war" dropped; theft only as art or work theft), and bare "Replika" dropped (it counted nearly every AI
match in r/replika as companionship). v1 to v2 lowered jobs, data centres and economy by 1-5 points; every direction
of change held. v3 (Dec) split and added issues alongside the LLM codebook, giving 23.

**Validation.** A random sample of 15 texts per issue (`issue_sample.csv`, seed 20261118), each with the text around
its first match, coded relevant or not. **[fill in: per-issue precision from the coded v3 sample]**

**Outputs** (`<outputs_root>/issue_counts/latest/`): `issue_monthly.csv` (subreddit, category, scope, month, issue,
posts, comments), `issue_sample.csv`, the list used, `run_info.json`; per-text flags (`item_flags/`) stay in the run
folder on the laptop.

**Limits.** Word lists measure mentions, not stance or framing. Some terms (automation, workers, training data) still
catch general tech talk, so read levels as rough and directions of change as the finding.

---

## 7. `09_topics.py` and `19_lda.R`: topics found in the texts (analysis 2)

Full note with references and the reasons for each choice: `docs/methods_topic_model.md`. The paper's runs used the
class copy of `09_topics.py` (class `02_topics.py`), which added issue list v3 and the saved sample for the LDA; that
version is `09_topics.py` since 11 Dec. In brief:

- **Texts:** from the discovery half, every post (title and body) and comment of the five whole AI communities and the
  AI-matched posts and comments of the other focal subreddits; quotes, links, u/ mentions and markdown removed; exact
  duplicates and bot or template texts dropped; at least 20 words; from each subreddit's series start. Drawn before
  cleaning: each cell is put in a seeded random order and cleaned until it has enough texts (the same draw as
  cleaning everything).
- **Samples:** random within each subreddit × period cell: one model per subreddit (up to 2,000 texts per cell) and one
  pooled model (up to 1,000 per subreddit and period, so r/ChatGPT's volume does not dominate).
- **Pipeline:** sentence embeddings (`all-mpnet-base-v2`, run locally; `all-MiniLM-L6-v2` to iterate), UMAP to 5
  dimensions (cosine, 15 neighbours), k-means, labels by class-based TF-IDF on lemmatized words with English and Reddit
  stopwords ("AI" itself a stopword).
- **Choosing k:** a sweep scored by silhouette (in UMAP space), NPMI coherence, topic diversity and stability. All four
  tend to fall as k rises, so k was chosen as the largest value at which the scores stay in an acceptable range and
  topics read as distinct, keeping policy-relevant issues apart; k capped at 15. **[fill in from the run used:
  r/antiai k, the scores at each k (`k_sweep.csv`), run id]**. The paper reports the pooled model at k = 15 with
`all-mpnet-base-v2`.
- **Stability, precisely:** UMAP is fitted once; k-means is fitted 3 times with different seeds (each the best of 10
  starts), and the score is the mean adjusted Rand index of runs 2 and 3 against run 1. It tests the clustering's
  starting point, not UMAP or the sample, so it overstates stability; a stricter check varying the UMAP seed is listed
  under robustness.
- **Outputs** (`<outputs_root>/topics/latest/<label>/`): per model, topics with top words, word clouds, examples
  nearest each topic's centre, shares by subreddit and period (and by whether a text mentions any keyword issue),
  topic similarity, a map of the texts; `codebook_draft.csv`; and `sample/`, the drawn texts as the labels read them.

**LDA robustness check (`19_lda.R`).** LDA on the pooled sample `09_topics.py` saved, so both models see the same
documents and the same cleaned, lemmatized words (no re-cleaning). Unigrams; words in fewer documents than BERTopic's
label rule, max(2, min(5, documents / 200)), dropped, and documents left empty dropped and counted. Gibbs sampling
(`topicmodels`), k = 15, alpha = 5 / k, 1,000 burn-in draws then 2,000 iterations keeping every 100th, seed 100. Each
document's most likely topic gives shares comparable with BERTopic's one topic per text. Compared with the embedding
topics by adjusted Rand index and normalized mutual information (`run_info.json`) and topic by topic
(`compare_bertopic.csv`); the same charts as for BERTopic, with an intertopic distance map in place of the map of
texts. LDA is expected to do worse on short comments (Hong and Davison 2010), so agreement on the main topics is the
test, not identical topics. **Result (the paper, 45,816 documents):** weak agreement text by text (adjusted Rand index
0.19, normalized mutual information 0.26) but the main topics match: 80% of the documents in LDA's job-hunting topic
and 77% of its data-centre topic fall in one BERTopic cluster; AI art 57%, politics 53%, coding with Claude 52%.

**Validation.** Examples read and topics labelled for every model; topics compared with the keyword issues; LDA as
above. Post flairs in r/antiai (and the other case-study forums) give an outside label: which topics each flair's
posts get (M7, `11_network_figures.R`). Intrusion tests need outside coders and come after the submission.

---

## 8. The coding sample: allocation and `04_hand_sample.R`

**Allocation** (`config/allocation_full_run_20261206.csv`, the frozen draw behind the full run, from
`17_sample_allocation.py`; a new run of 17 writes to `outputs/sampling/` and does not change it). Two tiers of cells:
- **Focal:** the 17 focal subreddits by period (by quarter for the three case-study forums, r/antiai, r/accelerate
  and r/technology), posts and comments apart: 214 cells.
- **Category:** the rest of each of the 10 community types by period, posts and comments together, keyword matches
  only, drawn from the type's other subreddits: 50 cells.

In each cell, small cells are taken whole, mid-sized cells get the finite-population sample size n = c·N / (N + c − 1),
and large cells are capped at c. The full run uses c = 1,000: 158,348 texts in 264 cells (`n_cap1000`).

**Drawing a cell** (`scripts/sampling.R`, shared by 20 and 23). Candidates are the measurement half of the cell's
subreddit(s), kind(s) and months, from each subreddit's series start; keyword matches only outside the whole AI
communities and in category cells; known bot ids and template texts left out. Texts are drawn in a seeded random
order, keeping those that pass the topic model's rules (cleaned as in `09_topics.py`, at least 20 words, no duplicate
of a text already drawn).

**`20_hand_sample.R`: the hand-coded set.** 150 texts, spread over the cells in proportion to the cap-1,000
allocation by systematic sampling in the file's order (tier, group, kind, cell), so every group gets its share (seed
20261205; drawn 5 Dec, `outputs/hand_coding/20261205_145926_n150_cap1000/`). Written as an Excel coding sheet with
dropdowns for every field (relevance; up to three topics; up to three targets, each with a valence band; one emotion
and its targets; an arousal band; two flags), the codebook and instructions. Coded once, by the author, with codebook
v1, then recoded to v2 (`hand_coding_revised.xlsx`). `--blank-from` makes a blank sheet of the same texts for a second
coder; `--top-up` draws only what an earlier sample fell short of.

---

## 9. The codebook (v1 → v2)

Topics and targets were developed by iterative coding, informed by the topic models and the keyword issues, rather
than generated by TopicGPT as planned on 2 Dec. Codebook v1 (4-5 Dec) was used to hand-code the 150 texts and revised
to v2 (6 Dec; each change tied to the texts that prompted it, `docs/llm/LLM_Prompt_v2_changes.md`).

| Field | Codebook v2 (`config/codebook_v2.csv`) |
|---|---|
| Relevance | Is the text about AI (true / false) |
| Topics | Up to 3 of 25 topics; a new topic proposed only if none fits |
| Targets | Up to 3 of 14 targets (AI technology, AI products, AI companies, government, artists and creators, pro- and anti-AI people, ...), each with a valence from -1 to 1 |
| Emotion | One dominant emotion of 11 (anger, disgust, fear, sadness, disappointment, joy, excitement, optimism, relief, amusement, none) and up to two targets it is aimed at |
| Arousal | 0 to 100 for the text |
| Flags | Seeks information; anti-AI insult |

The writer's expressed emotion is coded, not the reader's reaction. Valence and arousal are compared with the hand
codes in five bands (valence very negative to very positive; arousal very low to very high).

---

## 10. `21_model_selection.R` and `22_model_selection_round_2.R`: choosing the model

**What they do.** Send the hand-coded texts to each candidate model, score its answers against the hand codes, and
choose the cheapest model that meets a quality threshold (adapted from the course's week 15 script).
- **Candidates** (`config/llm_models.csv`): 9 models from OpenAI, Anthropic and Google, each run 3 times on every text.
- **Request** (`scripts/llm.R`, shared with 23): the codebook prompt as the system message (`docs/llm/LLM_Prompt_<v>.md`),
  the text as JSON with its subreddit, kind and title, and a structured-output schema (`config/llm_schema_<v>.json`).
- **Quality, per dimension:** relevance (accuracy, MCC); topics and targets (micro-F1, Jaccard); emotion (accuracy,
  macro-F1, kappa); valence and arousal (same band, within one band); flags (F1); run-to-run consistency.
- **Score:** the mean of topic micro-F1, target micro-F1 and emotion macro-F1; threshold 0.6.
- **Cost:** tokens used × the model's prices, projected to the full run at batch prices.

Responses are saved as they arrive (by prompt version, model and run), so a run resumes, and the models could code
the sample while it was being hand-coded without the hand coder seeing their answers.

**Round 1** (`21`, codebook v1, with reasoning fields) chose gemini-3.1-flash-lite on 6 Dec. **Round 2** (`22`, codebook
v2) ran each model with and without reasoning fields; the variant without reasoning is what the full run sends.
Round 2 without reasoning: claude-haiku-5-5 0.621 (runs 0.611-0.638), gpt-6-luna 0.603; the ceiling model, gpt-6.1-sol,
0.685. **Chosen: claude-haiku-5-5**, the cheapest model above the threshold (projected about $111 for the full run).
By dimension: topic micro-F1 about 0.69-0.70, target micro-F1 0.68-0.72, valence in the same band about 0.63-0.65,
arousal in the same band about 0.50-0.53, emotion macro-F1 0.45-0.50
(`outputs/model_selection/20261206_043348_round2_no_reasoning/metrics_by_run.csv`).

---

## 11. `23_full_classification.R`: the full run

**What it does.** Draws the cap-1,000 sample (section 8; seed 20261206) and codes it with the chosen model through the
provider's batch API (`scripts/batch.R`: half the standard price, results within 24 hours). Settings are in
`config/full_run.yaml`: claude-haiku-5-5, codebook v2, no reasoning fields.

- **Pilot first:** 100 texts; the rest are sent only if at least 95% of the pilot's answers are valid.
- **Batches** of 2,000 texts, up to 10 at a time; the script resumes from its saved state if stopped.
- **Checks on every answer:** valid JSON, known codes, valence -1 to 1, arousal 0 to 100, emotion targets among the
  text's targets; failed or invalid texts are resent with `--retry-failed`.

**Result.** 150,908 texts drawn (106 of 264 cells short of their allocation, 7,440 texts in all, mostly small cells
where every eligible text was taken); 150,880 valid answers on the first pass, and all but one after two retries.
Cost $105.80 at batch prices. Outputs (`<outputs_root>/full_run/claude-haiku-5-5_v2_no_reasoning/`):
`classifications.parquet/.csv` (one row per text), `targets.csv`, `topics.csv`, `cells.csv`, `run_info.json`.

**Data handling.** Only the sample is sent, as cleaned text with its subreddit and no usernames or pseudonyms. On the
provider's commercial API terms (checked 2 Dec 2026) inputs are not used for training and are deleted after a limited
period by default. A hosted model was chosen over a local one on 4 Dec (decision log).

---

## 12. `24_audit_full_run.R`: checks before analysis

Ten checks on the full run (`<outputs_root>/audit/audit.md`, one CSV per table): texts and unique ids; texts per cell
against the allocation; AI relevance by category, period, kind and subreddit (a second precision check on the keyword
filter); topics per text and proposed new topics; emotions (adding to 100% of texts about AI) and their targets;
targets and their valence; arousal and the valence and arousal distributions; flags; missing data; and the weighting
design (the weights add up to each category's N).

**Findings used elsewhere:** outside the AI communities, 95% of keyword-matched texts are about AI (87% before ChatGPT,
97% in 2026); in the focal AI communities taken whole, 78-93%. Rule breaks kept: 186 targets listed twice in a text
(averaged), 161 emotion targets not among the text's targets, 41 texts about AI with neither a topic nor a proposed
topic. About 5% of texts about AI fit no topic.

---

## 13. `25_results.R`: weighted results

**Weighting** (`scripts/full_run_data.R`, shared with 24 and 27). One combined design, in which every population text
belongs to one stratum:
- **Focal strata:** a focal subreddit's posts or comments in a period, weight N / valid answers.
- **Remainder strata:** per category and period, the texts outside its focal subreddits, represented by the category
  tier's texts from non-focal subreddits, weight N_remainder / valid answers. Category-tier texts from focal
  subreddits are left out: their population is in the focal strata.

So estimates describe the population of texts about AI, not the drawn sample. Every estimate has a 95% interval
(Taylor linearisation of a weighted mean over these strata, no finite-population correction) and its unweighted n.

**Results**, as tables and figures (`<outputs_root>/figures/R*.png`, `tables/`, listed in `results_index.md`):
1. **Topics:** share of texts about AI with each topic, by community type, period, focal subreddit and the three case
   studies (r/antiai, r/accelerate, r/technology). A text can have several topics, so shares add to more than 100%.
2. **Valence and arousal:** a text's valence is the mean over its targets; valence toward each target uses the texts
   that evaluate it; arousal per text.
3. **Discrete emotions:** each emotion and none, adding to 100% of texts about AI.
4. **Topics and affect:** valence, arousal and emotion by topic.

"All communities" is dominated by the AI communities, which hold about three quarters of the texts about AI, so
"outside AI communities" is shown beside it. Heatmap cells with fewer than 30 texts are left grey.

---

## 14. `26_emotion_benchmarks.py`: open-source emotion models

A convergent-validity check on the LLM's emotion, valence and arousal codes, with two local models (no text leaves the
computer):
- **GoEmotions** (`SamLowe/roberta-base-go_emotions`; Demszky et al. 2020): the strongest of its 28 labels is taken as
  given and mapped to the codebook's 11 (neutral and labels with no code to none). A second reading takes the strongest
  of the 27 emotions, ignoring neutral.
- **PERT-EmoPair** (`edsi-umd/PERT-EmoPair`): valence, arousal and dominance for the text. Its scale is not
  documented, so it is compared by correlation only (Pearson and Spearman).

**Texts:** the 150 hand-coded texts, and a random 2,000 of the full run's texts about AI (excluding the hand-coded ones).

**Results** (`outputs/emotion_benchmarks/20261206_174335/`):
- **GoEmotions** agrees weakly with the hand codes (kappa 0.08, accuracy 0.43) and with the LLM (kappa 0.17 on the
  2,000), while the LLM agrees with the hand codes at kappa 0.47-0.49 (macro-F1 against the hand codes: LLM 0.48,
  GoEmotions 0.15; the paper's figures). The gap reflects the different label sets (28
  mapped to 11, a judgement) and training on short comments, as well as quality.
- **PERT-EmoPair** correlates with the LLM (Spearman 0.64 for valence, 0.69 for arousal, 0.60 for valence toward AI
  technology) and with the hand codes (0.68, 0.55). The LLM agrees with the hand codes more closely than PERT-EmoPair
  does (0.77, 0.65).
- **Circumplex check:** each emotion's mean PERT valence and arousal (anger and fear should sit at negative valence
  and higher arousal, joy and excitement at positive valence).

---

## 15. Descriptive figures: `07_figures.R` (the paper: class `11_descriptive figures.R`)

**What it does.** The paper's descriptive figures were drawn by the class repo's `11_descriptive figures.R`, a renamed
subset of this repo's `07_figures.R` plus the M7 flair figures of `11_network_figures.R`; the exact figures submitted
are kept in `outputs/figures/runs/20261211_comm5500_paper/`. Since 11 Dec, `07_figures.R` is the one figure script:
it reads `ai_filter/latest/monthly_counts_adjusted.csv` (bot-adjusted counts) and
`issue_counts/latest/issue_monthly.csv` from section 6, and draws every figure below except M7 (11). r/mentalhealth is
left out. Figure names in the paper (F1a, F5a, ...) differ from 07's (F1b, F5b, ...); the paper's list is its appendix C.

- **F1 treemaps:** posts and comments by subreddit; "AI posts and comments" counts every post and comment in the
  whole AI communities and only AI-matched ones elsewhere.
- **F2-F4:** comments per month by community type; AI share of posts and of comments (AI-matched ÷ all); AI comments in
  threads not about AI (÷ all comments). Lines are 3-month averages.
- **F5 data centres:** mentions per 100,000 posts and comments, by community type and by subreddit (a separate measure,
  not part of the AI share).
- **F6:** AI subreddits' active users (posted or commented that month), and r/antiai against r/ChatGPT: members and
  weekly visitors (Reddit's community pages, 18 Nov 2026) and active users.
- **F7-F8 keyword issues:** the top 15 issues, overall and by focal subreddit; issues by community type and period;
  a heatmap by community type (Jan-Oct 2026); issue content by community type.
- **F9:** bot accounts and template texts removed, by subreddit.
- **M7 post flairs:** posts, comments and users by flair in the three case-study forums, over the latest four full
  quarters.

---

## 16. Validation summary

| Step | Check | Result |
|---|---|---|
| Data collection | Archived comments vs Reddit's `num_comments`; completeness and gap checks | Pilot coverage 1.02-1.04 (2023-26); known gaps in section 17 |
| AI filter | Three hand-coded precision and recall rounds (first 62 subreddits); relevance in the LLM sample | About 97% precision; recall gaps closed by new terms; 95% about AI in the LLM sample outside AI communities |
| Bot removal | Templates read by hand; counts before and after | See section 4 |
| Keyword issues | 15 coded texts per issue; v1 → v2 → v2.1 → v3 | Directions unchanged v1 → v2; per-issue precision **[fill in]** |
| Topic models | Examples read; k sweep; seed stability; LDA on the same documents | Topics labelled; ARI and NMI **[fill in]**; flair check (M7); intrusion and UMAP-seed checks after submission |
| Keyword issues vs LLM topics | Agreement between each issue and the LLM topics it maps to (`llm_topics`) | **[fill in]** |
| LLM codebook | Iterative coding, v1 → v2 on 150 hand-coded texts | 25 topics, 14 targets, 11 emotions |
| Model selection | 9 models × 3 runs against the 150 hand-coded texts, two rounds | claude-haiku-5-5 0.621 (threshold 0.6; ceiling 0.685) |
| Full run | Audit (section 12) | 150,908 texts; 1 without a valid answer; rule breaks listed |
| Emotion benchmarks | GoEmotions and PERT-EmoPair against the hand codes and the LLM | Convergent, not exact (section 14) |

Planned after the submission: a second coder on the 150 texts, a fresh hold-out set coded with v2, intrusion tests.

---

## 17. Limitations

**Data**
- **Sample:** 149 subreddits chosen by rules, not a random sample of Reddit; AI subreddits were chosen in 2025-26 partly
  because they are large now, and several did not exist before late 2022, so their growth as a category is partly
  built in.
- **Reddit is not the public** (McGregor 2020): the results describe discussion on Reddit.
- **Collector change** (Pushshift to Arctic Shift) in 2023, with a visible break around June 2023.
- **Data gaps:** r/AntiConsumption has posts but no comments in Aug-Dec 2023, Sep-Dec 2025 and Jul-Oct 2026; single
  zero-comment months in r/AIJobs, r/HuggingFace, r/MistralAI, r/accelerate, r/aislop; r/ChatGPTCoding in Jul 2026.
- **Small subreddits** (r/progressive, r/ExtinctionRebellion, r/Liberal, r/NeutralPolitics and others) are too small for
  monthly shares.
- **Shrinking denominators:** political and debate subreddits lost 21-75% of their volume between Sep 2025 and Sep
  2026, so counts are reported with shares.
- **Keyword filter:** lower-case "ai" adds a few false matches (typos for "I"). Recall outside the AI communities was
  not sampled, and vocabulary changed over the window, so part of the growth in AI talk could be measurement.

**Topic models**
- **Results depend on k:** e.g. in r/antiai, work overtakes art at both k = 6 and k = 10, but data centres overtaking
  art holds only at k = 6.
- **One topic per text** in both models, while a comment can touch several (the LLM codes up to three).

**The LLM coding**
- **Moderate agreement with the hand codes** (0.62; section 10). Discrete emotions are the least reliable dimension:
  report them as aggregate shares, not for single texts or small groups.
- **Agreement is an upper bound:** the codebook was revised on the same 150 texts later used to choose the model, and
  there is no fresh hold-out set coded with v2.
- **One hand coder**, who also wrote the codebook: no inter-coder reliability yet.
- **Coded once:** the full run has one answer per text, while model selection showed run-to-run variation (0.61-0.64).
- **One emotion per text**, and 42% of texts about AI have none: mixed or weak emotions are not captured.
- **Codebook gaps:** about 5% of texts about AI fit no topic; some "other" targets recur (students, Elon Musk,
  humanity, non-elected political actors, article authors); subreddit moderation notices were not filtered out.

**Sampling and weighting**
- **Texts of 20 words or more.** Shorter texts were excluded, while the weights use each cell's N of all AI texts.
- **Category cells drew keyword matches only**, while the AI communities' N counts every text, so the AI communities
  outside the five focal ones are represented by their keyword-matched texts.
- **Allocation counts for the AI communities** were computed before they were extracted whole; the weights for those
  cells could be recomputed from `cells.csv` (`candidates_measurement_half`). Noted, not rerun.
- **No text drawn twice:** focal subreddits were under-represented in their category cells (Politics: partisan drew 44%
  of its allocation). The combined design handles this, assuming focal and category N are counted alike.
- **Short cells:** 106 of 264 cells drew fewer texts than allocated; a few focal quarter cells drew none.
- **Intervals** are design-based and leave out classification error.

---

## 18. Where the numbers come from

| Number | File |
|---|---|
| Volumes, AI shares, data-centre rates | `monthly_counts_adjusted.csv` (`bots/latest/`); each paper figure's CSV in `outputs/figures/runs/20261211_comm5500_paper/` |
| Keyword issue shares | `outputs/issue_counts/latest/issue_monthly.csv` (the paper's run; the earlier keyword-only run is in `issue_counts/runs/_pre_merge_20261211_aipol_latest/`) |
| Bot templates | `outputs/bots/latest/bot_templates.csv` (this repo) |
| Topic model settings and scores | `outputs/topics/latest/<label>/` (`run_info.json`, `k_sweep.csv`) |
| LDA and its agreement with BERTopic | `outputs/lda/latest/<label>_k<k>/` (`run_info.json`, `compare_bertopic.csv`) |
| Precision and recall of the AI filter | the coded samples in `outputs/ai_filter/runs/<id>/` (this repo) |
| Model selection | `outputs/model_selection/<run>/` (`selection.csv`, `metrics_by_run.csv`) |
| Full run counts and cost | `outputs/full_run/claude-haiku-5-5_v2_no_reasoning/run_info.json` |
| Audit | `outputs/audit/audit.md` |
| Weighted results | `outputs/tables/`, `outputs/figures/`, `outputs/results_index.md` |
| Emotion benchmarks | `outputs/emotion_benchmarks/20261206_174335/` |

---

## References

- Demszky, D. et al. (2020) 'GoEmotions: A dataset of fine-grained emotions', *ACL*.
- Egami, N. et al. (2022) 'How to make causal inferences using texts', *Science Advances*, 8(42).
- Grootendorst, M. (2022) 'BERTopic: Neural topic modeling with a class-based TF-IDF procedure', arXiv:2203.05794.
- Hong, L. and Davison, B.D. (2010) 'Empirical study of topic modeling in Twitter', *SOMA workshop, KDD*.
- Koskie, Miller and Hall (2026): source of the core AI keywords. **[full reference to add]**
- McGregor, S.C. (2020) '"Taking the temperature of the room": How political campaigns use social media to understand
  and represent public opinion', *Public Opinion Quarterly*, 84(S1).
- Pessianzadeh, A. et al. (2026) 'In Generative AI We (Dis)Trust? Computational analysis of trust and distrust in
  Reddit discussions', *TACL*, 14.
- Further topic-model references: `docs/methods_topic_model.md`.
