# Methods note: topic discovery (`scripts/09_topics.py`)

Draft, 19 Nov 2026. For the methods section of the independent-study memo and the research memo.

## Where this sits: discover, then measure
Topic modelling is the **discovery** step of a discover-then-measure design (Egami et al. 2022). The topics it finds become a codebook (`codebook_draft.csv`). A classifier then **measures** those categories, along with the research memo's issue, emotion and political-framing categories, on texts the topic model never saw. That classifier is an LLM with codebook prompts, validated against two human coders, with DSL correction (Egami et al. 2026).

Every text is assigned to a discovery half or a measurement half by a hash of its ID, so the assignment never changes between runs. `09_topics.py` only reads the discovery half.

The topic model is not used as a measure in its own right. Topic shares in the memo are **descriptive and preliminary**.

## Why an embedding-based topic model
- **Reddit comments are short.** LDA (Blei, Ng and Jordan 2003) and its covariate version, the Structural Topic Model (Roberts et al. 2014; Roberts, Stewart and Tingley 2019), infer topics from which words co-occur within a document. With 30-word comments there is little co-occurrence to learn from, and LDA-family models perform poorly on short social media texts (Hong and Davison 2010; Yin and Wang 2014).
- **Embeddings use word meaning learned elsewhere.** Sentence embeddings (Reimers and Gurevych 2019) place a text by its meaning, using what the model learned in pre-training. Two comments about energy bills land close together even with no words in common ("my electric bill doubled" and "utility rates are up because of the server farm").
- **The architecture is the established one.** Embed, reduce with UMAP (McInnes, Healy and Melville 2018), cluster, then label clusters with class-based TF-IDF. This is BERTopic (Grootendorst 2022); Top2Vec (Angelov 2020) is a close variant. It is the same pipeline as the COMM 5000 `map_the_field.py` script, adapted to Reddit.
- **STM stays as a robustness check.** Run it on posts and longer comments, with community type x period as prevalence covariates, and compare its topics with these. STM's covariate estimates are the political-science standard, so agreement between the two methods strengthens the descriptive results.

## Choices and their grounds
| Choice | Setting | Why |
|---|---|---|
| Texts | Every post (title + body) and comment of the AI communities (r/ChatGPT, r/ClaudeAI, r/antiai, r/aiwars, r/accelerate; 05 `--whole-communities`), the keyword matches of the other study subreddits, Nov 2021 to Oct 2026 | In an AI community everything is about AI by the community's own definition, and keywords miss implicit references ("the model", "4o"), jargon and short replies. Per-cell caps keep the extra volume from changing a community's weight; off-topic talk (roleplay, space) forms its own clusters, labelled "not about AI". The `ai` flag is kept, so `--scope keywords` reruns on matches only as a sensitivity check, and comparisons of AI talk across community types can use the matched subset (decided 4 Dec 2026) |
| Cleaning | Remove quoted lines (they repeat the parent comment), links and markdown; drop exact duplicates (copypasta, bots) | Keeps each text's own words. Cleaning is light because embeddings use whole sentences; preprocessing choices can change unsupervised results (Denny and Spirling 2018), so record them |
| Minimum length | 20 words | Drops one-line reactions ("lol AI slop") that carry little topical content |
| Subreddits | 17: r/ChatGPT, r/ClaudeAI, r/antiai, r/aiwars, r/technology, r/jobs, r/LateStageCapitalism, r/politics, r/democrats, r/Conservative, r/Virginia, r/wisconsin (the 9 from the analysis memo plus r/ClaudeAI, r/aiwars and r/LateStageCapitalism, added Nov 2026), and r/AskReddit, r/environment, r/climate, r/recruitinghell and r/accelerate (added Dec 2026; r/accelerate from 2025-01 and r/antiai from 2025-03, their series starts: earlier items are strays from before the communities began). `--set memo12` gives the November 12 | Covers AI communities (general, negative and the pro/anti debate), tech, work, anti-capitalist left, general and partisan politics, two local data-centre states, a general-purpose forum and environment; and pairs of negatively and neutrally valenced issue communities (r/jobs vs r/recruitinghell, r/technology vs r/antiai), and the anti- and pro-AI pair (r/antiai vs r/accelerate), with each community's usual tone measured rather than assumed. r/AskReddit's AI talk before ChatGPT may be thin: check its cells (`run_info.json`) |
| Samples | **Per subreddit:** up to 5,000 texts per period, one model per subreddit (topics as each community discusses them). **Pooled:** up to 1,500 per subreddit and period, one model across all of them (comparable topics, with r/ChatGPT's volume capped) | Random within each subreddit x period cell, so shares are estimated within cells |
| Periods | Before ChatGPT (Nov 2021 to Nov 2022), Dec 2022-2024, 2025, Jan-Oct 2026 | Matches the descriptive findings: the ChatGPT step and the 2025 rise |
| Embedding model | `all-mpnet-base-v2` (`all-MiniLM-L6-v2` as a faster option), run locally | See below |
| Reduction | UMAP, cosine distance, 15 neighbours: 5 dimensions (min_dist 0) for clustering, 2 for plots | BERTopic's defaults. Clustering in few dimensions avoids the curse of dimensionality; the earlier script used 20, which is worth checking as a robustness setting |
| Clustering | k-means across a sweep of k; HDBSCAN (Campello, Moulavi and Sander 2013) as a check | k-means gives every text a topic, so shares add to 100 and the codebook covers everything. HDBSCAN can leave texts unassigned (often a large share on social media), so the script reports how much and how well it agrees with k-means |
| Choosing k | Silhouette (Rousseeuw 1987) in UMAP space, NPMI coherence (Bouma 2009; Lau, Newman and Baldwin 2014), topic diversity (Dieng, Ruiz and Blei 2020), stability across 3 seeds (adjusted Rand index); then reading examples | No single score is reliable. Automated coherence tracks human judgements only loosely (Hoyle et al. 2021), and UMAP distorts distances, so silhouette is a rough guide. Pick a k where the scores are reasonable and the topics read well. k is capped at 15: in the first full run the scores favoured 25, but 25 topics were too fine to read and name, and topics are meant to seed a codebook. The script writes full outputs for two candidate k (pooled 10 and 15; per subreddit 6 and 10) so they can be compared by reading |
| Labels | Class-based TF-IDF (below), unigrams and bigrams, words lemmatized (simplemma; using/used -> use), English stopwords plus Reddit filler and generic evaluative or conversational words (better, good, help, ask, feel), matched after lemmatizing; "AI" itself is a stopword | Every text matched an AI term, so "AI" would top every topic. ChatGPT, OpenAI, Anthropic and so on are kept: they are topics in themselves |
| Subsets | `--subset no_issue` (AI talk mentioning none of the 15 dictionary issues) and `--subset general_only` (AI talk matching only general terms such as "AI"); every run also reports topic shares split by both flags | The unlabelled majority is where the dictionary is blind, and where discovery adds most |

### Embedding model
- **Shared ground with prior work:** the sentence-transformers models are the standard input to BERTopic, which uses `all-MiniLM-L6-v2` by default (Grootendorst 2022). Both models are documented by Reimers and Gurevych (2019) and the sentence-transformers project.
- **Why mpnet:** `all-mpnet-base-v2` is the project's recommended general-purpose model for quality, while MiniLM is roughly five times faster with somewhat lower quality (see the sentence-transformers model overview). The MTEB benchmark (Muennighoff et al. 2023) is the standard comparison across embedding models if a newer one is considered.
- **Fit to Reddit:** the "all-" models were trained on over a billion sentence pairs, which include Reddit comment-reply pairs according to the model cards. That makes them well suited to Reddit language. Confirm against the model card before citing.
- **Practical reasons:** local models keep the texts on the laptop (as the data plan requires), cost nothing, and give the same result on every run. The earlier script's OpenAI option would send Reddit text to a third party, so it is not used here.

## Class-based TF-IDF, step by step
Ordinary TF-IDF scores a word for **one document**: frequent in this document, rare across documents. Averaging it over the documents in a cluster (as `map_the_field.py` does) lets rare words in short comments dominate, because a word used once in a 25-word comment gets a large weight.

Class-based TF-IDF (Grootendorst 2022) asks a different question: **which words distinguish this topic from the other topics?** It treats all texts in a topic as one long document:

> W(t, c) = tf(t, c) x log(1 + A / f(t))

- **tf(t, c):** how often term *t* occurs in topic *c*, divided by the number of words in topic *c* (its share of the topic's words).
- **f(t):** how often *t* occurs across all topics together.
- **A:** the average number of words per topic.

**Worked example.** There are 25 topics, each about 1,000 words long (A = 1,000).
- *"electricity"* occurs 30 times in the data-centre topic and 10 times in all the others combined. So f = 40, and tf in the data-centre topic is 30 / 1,000 = 0.03.
  - weight = 0.03 x log(1 + 1,000/40) = 0.03 x log(26) = 0.03 x 3.26 ≈ **0.098**
- *"people"* occurs about 40 times in **every** topic. So f = 1,000, and tf in the data-centre topic is 0.04.
  - weight = 0.04 x log(1 + 1,000/1,000) = 0.04 x log(2) = 0.04 x 0.69 ≈ **0.028**

"People" is more frequent within the topic but is everywhere, so it ranks far below "electricity", which marks this topic out. The log(1 + ...) keeps every weight positive, and dividing by the topic's length stops large topics from dominating.

In the script, `ctfidf()` sums the word counts of each topic's texts, then applies the formula. `top_terms()` takes the highest-weighted terms and skips a single word once a higher-ranked two-word phrase contains it.

## Validation (what makes the topics usable in the memo)
1. **Read the examples.** `examples.csv` holds the 10 texts nearest each topic's centre. Label each topic and write a one-line description in `topics.csv`. Mark topics that are incoherent or mixed.
2. **Intrusion checks** (Chang et al. 2009; Ying, Montgomery and Stewart 2022). For a sample of topics, can a reader spot an intruding word among a topic's top words, or an intruding text among its examples? A short version is enough for the memo.
3. **Compare with the dictionary.** Do the topics line up with the 15 keyword issues where both exist (`shares.csv` splits by `has_issue`)? Which topics appear only among texts that mention no issue?
4. **Stability.** Check the k sweep's adjusted Rand index across seeds; rerun one model with MiniLM or with 20 UMAP dimensions and compare.
5. **Robustness.** STM on posts and longer comments.

The general principle follows Grimmer and Stewart (2013): automated text methods need validation for each use, and topic models are tools for reading at scale, not substitutes for reading.

## Limitations
- **Topics are one per text.** k-means assigns each text to a single topic, while a comment can touch several. The classifier step measures categories that are not exclusive.
- **Thin early data.** Before ChatGPT, the political subreddits have few AI matches, so their "before" cells are small (counts are in `run_info.json`). Report the cell sizes alongside shares.
- **Topics are not stances or emotions.** A topic captures what a text is about, not the position it takes or the feeling it expresses; those come from the classifier.
- **Results depend on settings.** Topics vary with k, the sample and the seed. The pooled and per-subreddit models, the k sweep and the stability checks are there to show which topics are robust.

## References
- Angelov, D. (2020) 'Top2Vec: Distributed representations of topics', arXiv:2008.09470.
- Blei, D.M., Ng, A.Y. and Jordan, M.I. (2003) 'Latent Dirichlet allocation', *Journal of Machine Learning Research*, 3, pp. 993-1022.
- Bouma, G. (2009) 'Normalized (pointwise) mutual information in collocation extraction', *Proceedings of GSCL*.
- Campello, R.J.G.B., Moulavi, D. and Sander, J. (2013) 'Density-based clustering based on hierarchical density estimates', *PAKDD*.
- Chang, J. et al. (2009) 'Reading tea leaves: How humans interpret topic models', *NeurIPS*.
- Denny, M.J. and Spirling, A. (2018) 'Text preprocessing for unsupervised learning', *Political Analysis*, 26(2).
- Dieng, A.B., Ruiz, F.J.R. and Blei, D.M. (2020) 'Topic modeling in embedding spaces', *TACL*, 8.
- Egami, N. et al. (2022) 'How to make causal inferences using texts', *Science Advances*, 8(42).
- Grimmer, J. and Stewart, B.M. (2013) 'Text as data: The promise and pitfalls of automatic content analysis methods for political texts', *Political Analysis*, 21(3).
- Grootendorst, M. (2022) 'BERTopic: Neural topic modeling with a class-based TF-IDF procedure', arXiv:2203.05794.
- Hong, L. and Davison, B.D. (2010) 'Empirical study of topic modeling in Twitter', *SOMA workshop, KDD*.
- Hoyle, A. et al. (2021) 'Is automated topic model evaluation broken? The incoherence of coherence', *NeurIPS*.
- Lau, J.H., Newman, D. and Baldwin, T. (2014) 'Machine reading tea leaves: Automatically evaluating topic coherence and topic model quality', *EACL*.
- McInnes, L., Healy, J. and Melville, J. (2018) 'UMAP: Uniform manifold approximation and projection for dimension reduction', arXiv:1802.03426.
- Muennighoff, N. et al. (2023) 'MTEB: Massive text embedding benchmark', *EACL*.
- Reimers, N. and Gurevych, I. (2019) 'Sentence-BERT: Sentence embeddings using Siamese BERT-networks', *EMNLP-IJCNLP*.
- Roberts, M.E. et al. (2014) 'Structural topic models for open-ended survey responses', *American Journal of Political Science*, 58(4).
- Roberts, M.E., Stewart, B.M. and Tingley, D. (2019) 'stm: An R package for structural topic models', *Journal of Statistical Software*, 91(2).
- Rousseeuw, P.J. (1987) 'Silhouettes: A graphical aid to the interpretation and validation of cluster analysis', *Journal of Computational and Applied Mathematics*, 20.
- Ying, L., Montgomery, J.M. and Stewart, B.M. (2022) 'Topics, concepts, and measurement: A crowdsourced procedure for validating topics as measures', *Political Analysis*, 30(4).
- Yin, J. and Wang, J. (2014) 'A Dirichlet multinomial mixture model-based approach for short text clustering', *KDD*.
