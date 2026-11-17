# Data plan: AI politicization on Reddit

Status: agreed in outline 16 Nov 2026. Subreddit list and keyword dictionary are under manual review
(`config/subreddits.csv`, `config/keywords.csv`). No analysis scripts run until both are signed off.

## Inputs

- **Parquet**, built by [`reddit-data-pipeline`](https://github.com/ramirza1/reddit-data-pipeline):
  `E:\RedditArchive\derived\<subreddit>\{submissions,comments}\year=YYYY\`.
  46 subreddits, **Nov 2021 to Oct 2026** (Nov 2026 to be added in January).
  Nov 2021 to Nov 2022 is the one-year baseline before ChatGPT's release (30 Nov 2022).
- **Columns used**: id, subreddit, author, created_utc, score; title, selftext (posts); body,
  link_id, parent_id (comments); `meta_removal_type`, `meta_was_deleted_later` and related
  removal fields (from Nov 2023).
- **Later, via CIND**: whole-Reddit data for user histories outside the sample
  (CIND holds 2005-2022 as Parquet on cindsrv; 2023-24 as .zst; 2025-26 from the pipeline).

## Stages

Both the **filtered** AI working set and **unfiltered** activity data are kept.

1. **Denominators** (all data). Monthly posts, comments and active users per subreddit and
   category. Output: one small CSV. Comes first: every share is computed against it.
2. **AI filter, two levels** (all data).
   - *Thread level*: a submission whose title or text matches the dictionary is an AI thread; all
     its comments are AI-thread discussion.
   - *Comment level*: comments whose own text matches, **including comments in non-AI threads**
     (AI coming up inside other conversations: the most direct oil-spill signal).
   - Outputs: AI thread IDs and matched comment IDs with the terms matched; a precision sample
     (matches, by category) and a recall sample (non-matches from AI communities) for hand coding.
3. **AI working set** (filtered; goes to the laptop). Posts and comments of AI threads, plus
   AI-matched comments elsewhere, with the columns above. Authors replaced by pseudonym IDs.
   Used for topic modelling and later classification.
4. **User activity table** (unfiltered; compact). Per pseudonymized user: posts and comments per
   subreddit per month across all 46 subreddits. Used for:
   - the most active users of r/antiai (and a pro-AI comparison) and their involvement elsewhere,
     as a user-to-subreddit network weighted by comment counts;
   - cohort trajectories over time;
   - shares of activity by community type.
5. **Analysis outputs**: activity trends; AI share by community type (threads and comments);
   spread from r/antiai; topics in AI threads.

## Data rules

- **Removed by moderators** (`[removed]`, `meta_removal_type` = moderator/Reddit): kept, flagged.
  Central to moderation questions.
- **Deleted by the author**: text dropped, in line with Reddit's data terms asking users of its data
  to honour deletions. The row is kept (id, parent, time, subreddit) with text blanked, so reply
  trees stay intact and counts stay correct. Detection: author `[deleted]` with body `[deleted]`,
  and from Nov 2023 the `_meta` deletion flags. Exact rule to confirm against the data.
- **Bots and placeholders**: AutoModerator, accounts ending in "bot", `[deleted]` excluded from
  anything about users. `[deleted]` is not one person.
- **Pseudonymization** before any user-level work (as in the CMV study's `1b_pseudonymize_users`):
  one persistent table mapping username to an ID (U0000001...). New users are appended; IDs never
  change. The key is stored only on the external drive (`private_root`), never in this repo or OneDrive.
  u/username mentions inside text are replaced.
- **Presentation**: aggregates only; no usernames; paraphrase rather than quote posts.

## Storage

| What | Where |
|---|---|
| Parquet (input), extracts | external drive `E:\RedditArchive` |
| Pseudonym key | external drive `E:\RedditArchive\private` |
| AI working set, user activity table | laptop `work_root` (copied from the drive) |
| Figures, small tables | `outputs/` in this repo folder (not in Git) |
| Code, config, docs | this repo (GitHub, private) |

## Open decisions

- [ ] Subreddit list: the 46, plus which of Pessianzadeh et al.'s 33 others (each extra needs the
      per-subreddit torrent for 2021-2025 and a re-run of the 2026 extraction).
- [ ] Keyword dictionary: terms marked `review`; precision and recall checks after a first pass.
- [ ] Exact rule for detecting author-deleted content.
- [ ] Reddit-wide baseline for activity (reported daily active users, or Arctic Shift counts).
- [ ] Pro-AI comparison community for the r/antiai spread analysis (e.g. r/singularity, r/accelerate).

## References

- Pessianzadeh, A., Sultana, N., Van den Bulck, H., Gefen, D., Jabbari, S. & Rezapour, R. (2026).
  In Generative AI We (Dis)Trust? Computational Analysis of Trust and Distrust in Reddit Discussions.
  *TACL* 14: 1612-1638. Source of the 33 candidate subreddits and the GenAI keyword list (Appendix A).
