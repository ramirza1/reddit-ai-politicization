# Scripts

Added once `config/subreddits.csv` and `config/keywords.csv` are signed off. Planned, in order
(see `docs/data_plan.md`):

1. `01_denominators.py`: monthly posts, comments and active users per subreddit and category
2. `02_ai_filter.py`: thread-level and comment-level AI matches, plus precision and recall samples
3. `03_ai_working_set.py`: AI threads and matched comments, pseudonymized, to the laptop
4. `04_user_activity.py`: pseudonymized user x subreddit x month activity
5. `05_spread_network.py`: most active r/antiai users (and a pro-AI comparison) across subreddits
