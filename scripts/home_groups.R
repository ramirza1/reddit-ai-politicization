# Shared by 10_key_actors.R and 13_mixing_figures.R: colours and labels for users' home communities (from 12_mixing.py)
#
# With 12_mixing.py --split-politics, Politics is split into left, right and general (the three "Politics: ..." colours).
#
# Home community = the community group where a user is most active outside the forum that quarter. AI communities are
# one group in the measures; in the sociograms the main AI subreddits are named: the counterpart forum (r/accelerate
# on r/antiai's graph and vice versa) and the 3 AI subreddits most often the home of the users shown. The rest of the
# AI group is "Other AI subreddits".

HOME_BASE_COLS <- c("Politics" = "#1F4E79", "Politics: left" = "#4393C3", "Politics: right" = "#B2182B",
                    "Politics: non-partisan" = "#1F4E79", "Tech" = "#88CCEE", "Work and creative" = "#DDAA33",
                    "Environment" = "#44AA99", "State and local" = "#E07B39", "AskReddit" = "#444444",
                    "Other" = "#999999", "No other activity in the sample" = "#DDDDDD")
AI_NAMED_COLS <- c("#882255", "#AA4499", "#CC6677")      # the top AI subreddits
COUNTERPART_COL <- "#117733"
OTHER_AI_COL <- "#E7B6D0"
COUNTERPART <- c(antiai = "accelerate", accelerate = "antiai")

# home, ai_sub: vectors for the users drawn; forum: e.g. "antiai". Returns the label per user and the colours to use.
home_display <- function(home, ai_sub, forum, k = 3) {
  if (is.null(ai_sub)) ai_sub <- rep("", length(home))          # files written before 12 kept ai_sub
  home[is.na(home) | home == "Only this forum (in the sample)"] <- "No other activity in the sample"
  ai_sub[is.na(ai_sub)] <- ""
  is_ai <- home == "AI communities" & ai_sub != ""
  cp <- unname(COUNTERPART[tolower(forum)])
  cp_name <- if (!is.na(cp)) unique(ai_sub[is_ai & tolower(ai_sub) == cp]) else character()
  counts <- sort(table(ai_sub[is_ai & !(tolower(ai_sub) %in% tolower(cp_name))]), decreasing = TRUE)
  top <- head(names(counts), k)
  label <- ifelse(home == "AI communities",
                  ifelse(ai_sub %in% c(cp_name, top), paste0("r/", ai_sub), "Other AI subreddits"), home)
  cols <- c(if (length(cp_name)) setNames(COUNTERPART_COL, paste0("r/", cp_name[1])),
            if (length(top)) setNames(AI_NAMED_COLS[seq_along(top)], paste0("r/", top)),
            "Other AI subreddits" = OTHER_AI_COL, HOME_BASE_COLS)
  list(label = label, cols = cols)
}

# How much of each user's posting and commenting in the sample is in this forum
# Users with no share: they commented on the quarter's threads (threads belong to the quarter of their post) but have
# no posts or comments counted in the forum that quarter, e.g. they only commented after it ended.
SHARE_NA <- "No posts or comments counted that quarter"
SHARE_COLS <- c("Only here (no other activity in the sample)" = "#08306B", "Mostly here (over half)" = "#2171B5",
                "Partly here (a quarter to half)" = "#9ECAE1", "Mostly elsewhere (under a quarter)" = "#E3E3E3",
                setNames("#D9C3A0", SHARE_NA))
share_band <- function(x, n = length(x), na_label = SHARE_NA) {
  x <- if (is.null(x)) rep(NA_real_, n) else suppressWarnings(as.numeric(x))
  b <- as.character(cut(x, breaks = c(-Inf, 0.25, 0.5, 0.9999, Inf), right = TRUE,
                        labels = rev(names(SHARE_COLS)[1:4])))
  b[is.na(b)] <- na_label
  factor(b, levels = unique(c(names(SHARE_COLS), na_label)))
}
