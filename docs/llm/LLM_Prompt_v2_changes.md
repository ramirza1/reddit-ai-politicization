# Codebook v2: changes from v1

Changes made after round 1 of hand coding (150 texts, 6 Dec 2026), from
`docs/Post_round_1_codebook_revisions.md` and the decisions on it. The v1 prompt,
schema and codebook are unchanged.

| File | v1 | v2 |
|---|---|---|
| Prompt | `docs/LLM_Prompt_v1.md` | `docs/LLM_Prompt_v2.md` |
| Schema | `config/llm_schema_v1.json` | `config/llm_schema_v2.json` (same structure; new code lists) |
| Codebook | `config/codebook_v1.csv` | `config/codebook_v2.csv` |

## Codes

| Kind | v1 code | v2 code | Note |
|---|---|---|---|
| Topic | `using_chatbots` | `working_with_ai` | Merged (revision 12) |
| Topic | `claude_coding` | `coding_with_ai` | Renamed and widened to building AI agents and apps (revisions 2, 9) |
| Topic | `bots_social_media` | `ai_social_media` | Renamed and widened to the online information environment (revision 1) |
| Topic | `video_music_games` | `creative_media` | Renamed and widened to film, TV, literature, audiobooks, voice acting (revision 17) |
| Topic | `ai_images_slop` | `ai_images_slop` | Code kept; label "AI slop and fakes"; any medium; the content itself, not its spread (decision E) |
| Target | `employers` | `businesses_non_ai` | Renamed; includes owners, managers and bosses (revisions 7, 14b; decision B) |
| Target | (new) | `data_centers` | Revision 13 |
| Target | (new) | `economic_system` | Revision 18 |

25 topics (26 in v1), 14 targets (12), 11 emotions (unchanged).

## Where each revision is

| Revision | Change | Prompt section |
|---|---|---|
| General | Arousal rated apart from the emotion; "if None, arousal near 0" removed | 6 |
| General | Human band labels: valence very negative ... very positive; arousal moderate in the middle | Codebook, `04_hand_sample.R` (merged in PR #12) |
| 1 (row 4) | `ai_social_media`, incl. beneficial uses such as fact-checking | 2 |
| 2, 9 (rows 6, 29) | `coding_with_ai` ("Coding and AI development"); using an agent = Working with AI, building one = Coding (decision C) | 2 |
| 3 (row 6) | One overall valence per target when several entities in it are evaluated | 3, 4 |
| 4 (row 9) | Law and regulation includes copyright, IP, licensing, contracts; legal vs artistic framing split with AI art (decision D) | 2 |
| 5 (row 10) | Pro-AI and anti-AI people redefined; individual developers are pro-AI people (decision G); prefer existing targets; Reddit users rule | 3 |
| 6 (rows 12, 48) | Subreddit as context; not for attitudes, valence, emotion or arousal; in AI subreddits, an AI debate theme is enough for relevance (decision A) | General rules, 1 |
| 7, 14b (rows 16, 79) | `businesses_non_ai` | 3 |
| 8 (row 24) | Incidental AI references are relevant; topic = what the text is about | 1, 2 |
| 10 (row 30) | `seeks_information` excludes rhetorical and clarifying questions | 7 |
| 11 (row 37) | `ai_products` only when the product itself is evaluated; product as shorthand = `ai_technology` | 3 |
| 12 (row 50) | `using_chatbots` merged into `working_with_ai` | 2 |
| 13 (row 63) | `data_centers` target | 3 |
| 14 (row 65) | False keyword matches (AGI as income) | General rules, 1 |
| 15 (row 96) | Cultural works about AI relevant only if they engage with AI | 1 |
| 16 (row 98) | Disgust includes aversion and avoidance; irritation at a broken setting is anger (decision F) | 5 |
| 17 (row 136) | `creative_media` | 2 |
| 18 (row 138) | `economic_system` target | 3 |

Example 6 is recoded `coding_with_ai`; the other worked examples are unchanged.
