# Methods: the topic paper (COMM 5500)

Draft, 2 Dec 2026; topic model sections updated 8 Dec. Methods for the paper "What topics are discussed on Reddit in relation to AI, and how do they vary over
time and across communities?", written so sections can be lifted into the paper. Each script has its own section:
what it does, the choices made and why, how it was checked, and where its numbers come from. Numbers marked
**[fill in]** are in the named output file and should be copied from there, not from memory.

Related: `docs/methods_topic_model.md` (the full topic model note, with references), `docs/subreddit_selection.md`
(sample rules), `docs/data_plan.md` (storage and ethics), `docs/methods_networks_paper.md` (the other paper). The
COMM 5500 repo's `docs/project_progress.md` has the dated decision log and the AI use index.

---

## 1. Design

Three analyses on the same filtered dataset, moving from a researcher-defined vocabulary to topics found in the texts
to LLM labels checked by hand. Each step tests the one before: topics that appear only where the dictionary finds no
issue show what the dictionary misses.

| | Method | Scripts |
|---|---|---|
| Context | Descriptive statistics: volume and AI share of discussion by community type and over time | `01_ai_filter.py`, `01b_bot_texts.py`, `07_figures.R` |
| Analysis 1 | Dictionary: each AI match classified by the kind of keyword it used and by the issues it mentions | `04_term_counts.py`, `06_issue_counts.py` |
| Analysis 2 | Embedding-based topic model (BERTopic architecture), with LDA as a robustness check | `09_topics.py` here; run as `02_topics.py` and `03_lda.R` in the class repo |
| Analysis 3 | LLM classification of topics, emotions and targets against a codebook, checked against hand coding | class repo: `04`-`08` (`07_full_classification.R`) |

Analysis 2 is the discovery step of a discover-then-measure design (Egami et al. 2022): each text is assigned to a
discovery half or a measurement half by a fixed hash of its id, and the topic model reads only the discovery half.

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
(30 Nov 2022); "2026" means January to October 2026.

**Subreddits:** 150 with data (151 listed in `config/subreddits.csv`), in 11 community types, chosen by written rules
per type (`docs/subreddit_selection.md`): AI communities 42; State and local 58 (one subreddit per state and DC, plus
7 city and regional ones); Work and creative 17; Environment 8; Tech 6; Politics: general 4, partisan 5, ideological
5; Cross-partisan Q&A 3; Mental health 1; r/AskReddit as a general comparator. All 50 states were included, rather
than states chosen for data-centre activity, so the sample does not select on the outcome.

- **Series start:** subreddits whose names predate the AI product count only from the switch: r/Bard from Feb 2023,
  r/grok from Nov 2023, r/accelerate from Jun 2024 (its data starts then), r/AIBubble from Nov 2025.
- **r/mentalhealth** is in the data but left out of the figures and results: its rules ban posts about AI and
  chatbots, so its near-zero AI share reflects moderation, not interest.

**Volume** (24 Nov run, bot accounts excluded; `outputs/ai_filter/latest/monthly_counts_adjusted.csv`):
25.9M posts and 558.5M comments; 1.84M AI-matched posts and 12.59M AI-matched comments.

**Ethics.** Public posts only; no usernames in any analysis file; text stays on the laptop and drive; only aggregates
are shown; posts are paraphrased, not quoted. Text sent to any hosted LLM (analysis 3) is limited as set out in
section 9.

---

## 3. `01_ai_filter.py`: which posts and comments are about AI

**What it does.** Flags every post and comment in the 150 subreddits as AI-related or not, and counts activity per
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
- **Still to do:** precision and recall on the 89 subreddits added on 23 Nov (the rounds above covered the first 62).

**Outputs:** `flags/<subreddit>_<kind>.parquet` (id, month, ai, in_ai_thread, data_centre, removed, terms; no
usernames, no text), `monthly_counts.csv`, the hand-check samples, and a run folder with the dictionary used.

---

## 4. `01b_bot_texts.py`: templates among the AI matches

**What it does.** Finds AI-matched texts that are moderator or bot templates rather than discussion, and takes them
out of the AI counts (`monthly_counts_adjusted.csv`, which the figures use).

**Rules:**
- **Bot wording:** "I am a bot", "this action was performed automatically", "contact the moderators of this
  subreddit" and similar.
- **Templates:** the same text, at least 12 words long, posted at least 25 times in one subreddit, after removing u/
  mentions, links, numbers and case.

**History and results.** Written on 19 Nov, before filter version 2, when bot accounts were still in the AI counts:
it then removed about 790,000 AI-matched texts at the 62-subreddit stage (588,000 in r/ChatGPT, mostly AutoModerator
replies; r/Libertarian's AI share fell from 3.7% to 1.0% because one bot posted 1,279 "clanker" comments). Since filter
version 2 leaves bot accounts out at source, 01b now catches templates posted from ordinary accounts: 61,078 AI texts
in the 150-subreddit run (most in r/DefendingAIArt, about 14k, and r/antiwork, about 11k). Every template is listed in
`bot_templates.csv` for reading by hand. Under filter version 2, AI counts moved by 3% or less in most subreddits.

---

## 5. `05_ai_texts.py`: the AI working set

**What it does.** Collects the text of every AI-matched or data-centre post and comment (about 14M) from the Parquet
on the drive into one place on the laptop, with id, subreddit, month, score, thread and the filter's flags. No
usernames. Analyses 1-3 read this set, so they run without the drive.

---

## 6. `04_term_counts.py`: keyword kinds (analysis 1, part 1)

**What it does.** Counts posts and comments matching each keyword, per subreddit and month, from the flag files.

**Primary kind.** Each AI match also gets one primary kind, the most specific it matched, in the order company/person
> model/product > harm/issue > slang > technique > general. A comment matching "AI" and "Sam Altman" counts as
company/person; only matches on nothing but general terms count as general. Data centres are left out of the
primary kind. Because each match counts once, the kinds add up exactly to the AI totals (checked in every
subreddit-month); per-keyword counts do not (one text can match several keywords).

**What it shows.** Outside the AI communities, most AI talk uses general terms only (71-79% of AI matches in political,
local and AskReddit subreddits in 2026, 62-subreddit run), which is why keywords alone cannot say what the talk is
about and topic modelling is needed. **[refresh with the 150-subreddit run: `primary_kind_monthly.csv`]**

---

## 7. `06_issue_counts.py`: issues within AI talk (analysis 1, part 2)

**What it does.** For each AI-matched post or comment, records which of 15 issues it also mentions, using a list of
regular-expression terms per issue (`config/issues.csv`, 76 terms). An issue counts when any of its terms appears in
the same text as the AI match. A text can mention several issues, so shares do not add to 100; "(no issue)" counts AI
matches that mention none.

**The 15 issues:** jobs and work; art, creativity and copyright; slop and low-quality content; deepfakes and
misinformation; data centres, energy and water; education; mental health and companionship; safety and existential
risk; regulation and law; politicians and parties; military and geopolitics; economy, investment and bubble; privacy
and surveillance; health and medicine; using AI as a tool or source.

**Revisions:**
- **v1** (18 Nov): first list.
- **v2** (18 Nov): after reading the first issue sample, about 20 broad terms tightened, each change recorded in the
  `notes` column. For example: plural "jobs" or job phrases only (singular "job" was mostly "a better job"); water,
  energy and climate only as use, consumption, grid or climate change; AI companions only as AI girlfriends, companion
  apps or relationships with chatbots; bare "war" dropped; "stock photos", "free market" and "executive order" no
  longer match economy or politics; theft only as art or work theft.
- **v2.1** (19 Nov): bare "Replika" dropped. It counted nearly every AI match in r/replika as companionship and pushed
  the AI communities' pre-ChatGPT companionship share from 3.9% to 22.2%.
- v1 to v2 lowered jobs, data centres and economy by 1-5 points; every direction of change held.

**Validation.** A random sample of 15 AI matches per issue (`issue_sample.csv`), coded relevant or not.
**[fill in: per-issue precision from the coded v2.1 sample; coding in progress]**

**Limits.** Word lists measure mentions, not stance or framing. Some terms (automation, workers, training data) still
catch general tech talk, so read levels as rough and directions of change as the finding.

---

## 8. `07_figures.R`: descriptive figures

**What it does.** Draws the descriptive figures from the count tables, each saved with the table behind it
(`<figure>_data.csv`). Measures:
- **AI share of comments (or posts):** AI-matched comments ÷ all comments, per community type and month (3-month
  average). Relative to AskReddit: a type's share ÷ AskReddit's in the same month.
- **AI in non-AI threads (F4):** AI-matched comments in threads whose post is not AI-matched, ÷ all comments.
- **Data-centre mentions per 100,000 posts and comments (F5):** a separate measure, not part of the AI share. The
  state figures average the 51 state subreddits' rates, each counted once (DC included).
- **Treemaps (F1):** posts and comments by subreddit; "AI posts and comments" counts every post and comment in the AI
  communities and only AI-matched ones elsewhere.
- **Active users:** posted or commented at least once in the month, per subreddit (summed across subreddits, so a
  person active in two counts twice).

Figures use bot-adjusted counts, leave out r/mentalhealth and are dated by the run that made them
(`figures/runs/<id>/`).

---

## 9. Analysis 2: `09_topics.py`, embedding-based topic discovery

Full note with references: `docs/methods_topic_model.md`. The paper's runs were made in the class repo with
`02_topics.py`, a copy of `09_topics.py` (5 Dec 2026, same pipeline and settings) that also saves its sample for the
LDA. In brief:

- **Texts:** from the discovery half, every post (title and body) and comment of the five AI communities in the study
  set (r/ChatGPT, r/ClaudeAI, r/antiai, r/aiwars, r/accelerate, extracted whole) and the AI-matched posts and
  comments of the other subreddits (`--scope keywords` for matches only); quotes, links, u/ mentions and markdown
  removed; exact duplicates and bot or template texts dropped; at least 20 words. Drawn before cleaning: each cell is
  put in a seeded random order and cleaned until it has enough texts (the same draw as cleaning everything).
- **Subreddits:** 17 (r/ChatGPT, r/ClaudeAI, r/antiai, r/aiwars, r/technology, r/jobs, r/LateStageCapitalism,
  r/politics, r/democrats, r/Conservative, r/Virginia, r/wisconsin; added Dec 2026: r/AskReddit, r/environment,
  r/climate, r/recruitinghell, r/accelerate). The additions bring a general-purpose forum, environment as a topic, a
  negatively valenced careers community, and the pro-AI counterpart to r/antiai (an AI community from January 2025, its series start; r/antiai's is March 2025), so that
  negatively and neutrally valenced issue communities can be compared: r/jobs vs r/recruitinghell, r/technology vs
  r/antiai (and r/environment vs r/climate), and anti- vs pro-AI: r/antiai vs r/accelerate. Each community's usual tone is
  measured from its non-AI posts rather than assumed. The November runs' 12 are `--set memo12`.
- **Samples:** random within each subreddit × period cell: one model per subreddit (up to 2,000 texts per cell) and one
  pooled model (up to 1,000 per subreddit and period, so r/ChatGPT's volume does not dominate). Periods: before
  ChatGPT, Dec 2022-2024, 2025, 2026 (`--periods years` splits Dec 2022-2023 and 2024).
- **Pipeline:** sentence embeddings (`all-MiniLM-L6-v2` to iterate, `all-mpnet-base-v2` for final runs; local), UMAP
  to 5 dimensions (cosine, 15 neighbours), k-means, labels by class-based TF-IDF on lemmatized words with English and
  Reddit stopwords ("AI" itself a stopword).
- **Choosing k:** a sweep scored by silhouette (in UMAP space), NPMI coherence, topic diversity and stability. All four
  tend to fall as k rises, so k was chosen as the largest value at which the scores stay in an acceptable range and
  topics read as distinct, keeping policy-relevant issues apart; k capped at 15. **[fill in from the run used:
  pooled k, r/antiai k, the scores at each k (`k_sweep.csv`), embedding model, run id]**
- **Stability, precisely:** UMAP is fitted once; k-means is fitted 3 times with different seeds (each the best of 10
  starts), and the score is the mean adjusted Rand index of runs 2 and 3 against run 1. It tests the clustering's
  starting point, not UMAP or the sample, so it overstates stability; a stricter check varying the UMAP seed is listed
  under robustness.
- **Validation:** examples read for every topic; topics compared with the issue dictionary (shares split by whether a
  text mentions any issue); intrusion tests if time allows.

**LDA robustness check (`03_lda.R`, class repo):** LDA on the pooled sample `02_topics.py` saved, so both models see
the same documents and the same cleaned, lemmatized words. Gibbs sampling, k = 15, alpha = 5 / k (1,000 burn-in draws,
2,000 iterations, seed 100); rare words dropped by the rule BERTopic's labels use; each document's most likely topic
gives shares comparable with BERTopic's. Compared with the embedding topics by adjusted Rand index and normalized mutual
information, and topic by topic (`compare_bertopic.csv`). LDA is expected to do worse on short comments (Hong and
Davison 2010), so agreement on the main topics is the test, not identical topics. **[fill in: ARI, NMI and the
matched topics, from the run's `run_info.json` and `compare_bertopic.csv`]**

---

## 10. Analysis 3: TopicGPT (planned design, 2 Dec)

**Superseded (5-7 Dec 2026).** Analysis 3 became one LLM classification in the class repo: `07_full_classification.R`,
claude-haiku-5-5 with codebook v2, on a two-tier stratified sample from the measurement half, validated against 150
hand-coded texts. Its methods are in that repo (`docs/project_progress.md`). The 2 Dec design is kept below as the
record.

Following Pham et al. (2023), adapted so that several models can be compared on the same task:

1. **Codebook:** seeded from the embedding topics, refined once (one model's topic generation plus the author's edits),
   then frozen.
2. **Sample:** about 2,000 texts from the measurement half, stratified by subreddit and period, cleaned as in
   analysis 2. **Posts and comments later deleted by their authors are left out** (`meta_was_deleted_later` in the
   Parquet); the number removed is reported.
3. **Assignment:** each of three LLMs labels the same 2,000 texts against the frozen codebook. The model is a setting
   (a hosted API or a local server); every prompt, output, model name and version is logged.
4. **Hand coding:** about 200-300 of the texts coded by the author against the same codebook, once.
5. **Measures:** agreement between models (pairwise Cohen's kappa, Krippendorff's alpha) and each model's accuracy
   against the hand coding; the hand-coded set also allows design-based correction of downstream estimates
   (Egami et al. 2023).

**Data handling.** Only the sample is sent, as cleaned text with no usernames or pseudonyms. Hosted use depends on the
instructor's and the IRB's approval; on the providers' commercial API terms (checked 2 Dec 2026) inputs are not used
for training and are deleted within about 30 days by default. If the IRB requires it, the analysis is rerun with
local models.

---

## 11. Validation summary

| Step | Check | Result |
|---|---|---|
| Data collection | Archived comments vs Reddit's `num_comments`; completeness and gap checks | Pilot coverage 1.02-1.04 (2023-26); known gaps in section 12 |
| AI filter | Three hand-coded precision and recall rounds (first 62 subreddits) | About 97% precision; recall gaps closed by new terms |
| Bot removal | Templates read by hand; counts before and after | See section 4 |
| Issue lists | 15 coded texts per issue; v1 → v2 → v2.1 | Directions unchanged; per-issue precision **[fill in]** |
| Topic model | Examples read; k sweep; seed stability; LDA on the same documents (class repo) | First pass labelled; LDA comparison run (ARI, NMI **[fill in]**); r/antiai flair check before submission; intrusion and UMAP-seed checks after |
| LLM classification | Model selection and the full run against 150 hand-coded texts (class repo) | See the class repo; second coder and hold-out after submission |

---

## 12. Limitations

- **Sample:** 150 subreddits chosen by rules, not a random sample of Reddit; AI subreddits were chosen in 2025-26 partly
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
- **Lower-case "ai"** adds a few false matches (typos for "I"). Recall outside the AI communities was not sampled, and
  vocabulary changed over the window, so part of the growth in AI talk could be measurement.
- **Topic results depend on k:** e.g. in r/antiai, work overtakes art at both k = 6 and k = 10, but data centres
  overtaking art holds only at k = 6.

---

## 13. Where the numbers come from

| Number | File |
|---|---|
| Volumes, AI shares, data-centre rates | `outputs/ai_filter/latest/monthly_counts_adjusted.csv`; each figure's `_data.csv` |
| Keyword kinds | `outputs/term_counts/latest/primary_kind_monthly.csv` |
| Issue shares | `outputs/issue_counts/latest/issue_monthly.csv` |
| Bot templates | `outputs/bots/latest/bot_templates.csv` |
| Topic model settings and scores | the run's `run_info.json` and `k_sweep.csv` (`outputs/topics/latest/<label>/`) |
| Precision and recall | the coded samples in `outputs/ai_filter/runs/<id>/` |

---

## References

- Egami, N. et al. (2022) 'How to make causal inferences using texts', *Science Advances*, 8(42).
- Egami, N. et al. (2023) 'Using imperfect surrogates for downstream inference: Design-based supervised learning for
  social science applications of large language models', *NeurIPS*. (Check the version cited in the class; the
  project notes also refer to Egami et al. 2026.)
- Grootendorst, M. (2022) 'BERTopic: Neural topic modeling with a class-based TF-IDF procedure', arXiv:2203.05794.
- Hong, L. and Davison, B.D. (2010) 'Empirical study of topic modeling in Twitter', *SOMA workshop, KDD*.
- Koskie, Miller and Hall (2026): source of the core AI keywords. **[full reference to add]**
- McGregor, S.C. (2020) '"Taking the temperature of the room": How political campaigns use social media to understand
  and represent public opinion', *Public Opinion Quarterly*, 84(S1).
- Pessianzadeh, A. et al. (2026) 'In Generative AI We (Dis)Trust? Computational analysis of trust and distrust in
  Reddit discussions', *TACL*, 14.
- Pham, C.M. et al. (2023) 'TopicGPT: A prompt-based topic modeling framework', arXiv:2311.01449.
- Further topic-model references: `docs/methods_topic_model.md`.
