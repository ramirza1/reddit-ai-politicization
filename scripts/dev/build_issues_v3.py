# Provenance: COMM_5500_Project-Analysis scripts/dev/build_issues_v3.py (commit cfa247e), brought here on 11 Dec 2026.
"""Build the draft issues list (v3) mapped to the LLM codebook v1 topic codes, and test every pattern
with pyarrow's RE2 matcher (the engine 06_issue_counts.py uses) on texts it should and should not match."""
import csv
import pyarrow as pa
import pyarrow.compute as pc

# status: kept (v2.1 unchanged) | changed (v2.1 pattern edited) | yours (term you added 4 Dec, pattern drafted)
#         suggested (new term from me) | moved (v2.1 term, new topic)
# include: what I recommend; every row whose status is not "kept" is for review.
R = []
def row(topic, term, pattern, status, notes="", cs="no", include="yes", hits=(), misses=()):
    R.append(dict(issue=topic, term=term, pattern=pattern, case_sensitive=cs, include=include,
                  status=status, notes=notes, _hits=hits, _misses=misses))

# ---------------------------------------------------------------- Work and the economy
row("job_hunt", "job search", r"\b(?:job[\s-]+(?:search\w*|hunt\w*|seekers?|seeking|applications?|offers?|openings?|postings?|listings?|boards?)|job[\s-]?hunting|(?:looking|searching)\s+for\s+(?:a\s+)?(?:new\s+)?(?:job|work|role)|appl(?:y|ying|ied)\s+(?:for|to)\s+(?:\d+\s+)?(?:jobs|roles|positions)|cover\s+letters?)\b",
    "yours", "Covers your 'looking for work' and 'applications'; job phrases moved here from the old 'jobs' term. Bare 'applications' dropped (software applications)",
    hits=["been job hunting for months", "I applied to 300 jobs", "looking for a new job", "write my cover letter"],
    misses=["web applications are easy", "job loss is coming"])
row("job_hunt", "resume", r"\b(?:r[eé]sum[eé]s|résumé|(?:my|your|a|the|his|her|their)\s+resume)\b",
    "yours", "Verb 'resume' (resume training) excluded by requiring a determiner or the plural",
    hits=["ChatGPT rewrote my resume", "AI screens résumés", "tailoring resumes"], misses=["resume the download", "we resume work"])
row("job_hunt", "CV", r"\b(?i:my|your|a|the|their|his|her)\s+CVs?\b",
    "yours", "Case-sensitive CV after a determiner: bare 'CV' is usually computer vision in AI communities", cs="yes",
    hits=["sent my CV to 50 places", "Your CV gets filtered"], misses=["CV and NLP models", "my cv"])
row("job_hunt", "interviews", r"\b(?:(?:job|technical|phone|coding|behaviou?ral|final|first|second|virtual|AI|video)[\s-]+interviews?|interview(?:ing|ed)\s+(?:for|with|at)|interview\s+process)\b",
    "yours", "Bare 'interview' left out: podcast and press interviews with AI figures are common",
    hits=["my technical interview was run by an AI", "interviewing for a junior role", "the interview process is broken"],
    misses=["Altman said in an interview", "great interview with Hinton"])
row("job_hunt", "application screening", r"\b(?:(?-i:ATS)|applicant\s+tracking|screen(?:s|ed|ing)?\s+(?:out\s+)?(?:resumes|r[eé]sum[eé]s|applicants|candidates|applications)|auto[\s-]?reject\w*)\b",
    "yours", "ATS case-sensitive",
    hits=["the ATS rejected me", "AI screening candidates", "got auto-rejected"], misses=["ats", "screen time"])
row("job_hunt", "recruiting", r"\b(?:recruit(?:er|ers|ing|ment)|hiring\s+(?:managers?|process|teams?)|LinkedIn)\b",
    "suggested", "Replaces bare 'hiring' (below)",
    hits=["recruiters use AI now", "the hiring manager", "LinkedIn is full of AI posts"], misses=["hiring freeze"])
row("job_hunt", "hiring", r"\bhiring\b", "changed",
    "Recommend dropping: bare 'hiring' splits between job seeking (hiring process) and labor commentary (stopped hiring, hiring freeze), now covered by 'recruiting' and 'hiring freeze'",
    include="no")
row("job_hunt", "opportunities", "", "yours", "Recommend dropping: too broad on its own; 'job opportunities' is covered under career terms", include="no")

row("labor_automation", "jobs", r"\b(?:jobs|job\s+(?:loss|losses|cuts?|security|market|displacement)|(?:lose|lost|losing|took|take|taking|steal|stole|stealing|replac\w*|kill\w*|eliminat\w*)\s+(?:my|your|their|our|his|her|people'?s|the|all\s+the|all\s+our)\s+jobs?)\b",
    "moved", "From the old 'Job hunting' term: job loss and 'jobs' (plural) are labor commentary under the new codebook. 'Steve Jobs' still matches: rare",
    hits=["AI will take all the jobs", "job security is gone", "they're replacing our jobs"], misses=["a better job", "good job"])
for term, pat, notes in [
    ("unemployment", r"\bunemploy\w*", ""),
    ("replacing workers", r"\breplac\w*\s+(?:workers|jobs|people|humans|employees|us|staff)\b", ""),
    ("automation", r"\bautomat(?:e|ed|es|ing|ion)\b", ""),
    ("labour market", r"\b(?:job|labou?r)\s+market\b", ""),
    ("layoffs", r"\b(?:lay[\s-]?offs?|laid[\s-]+off)\b", ""),
    ("workers", r"\b(?:workers?|employees?|workforce)\b", ""),
    ("careers and wages", r"\b(?:careers?|wages?|salar(?:y|ies)|paychecks?)\b", ""),
]:
    row("labor_automation", term, pat, "kept", notes)
row("labor_automation", "hiring freeze", r"\b(?:hiring\s+freezes?|(?:stop(?:ped)?|not|aren'?t|isn'?t|no\s+longer)\s+hiring)\b",
    "suggested", hits=["companies stopped hiring juniors", "a hiring freeze"], misses=["hiring manager"])
row("labor_automation", "entry-level and juniors", r"\b(?:entry[\s-]level|junior\s+(?:roles?|devs?|developers?|positions?|engineers?|jobs?)|white[\s-]collar|blue[\s-]collar)\b",
    "suggested", hits=["entry-level jobs are gone", "no junior roles left", "white collar work"], misses=["junior year"])
row("labor_automation", "outsourcing", r"\b(?:outsourc\w*|offshor\w*)\b", "suggested", "Not AI-specific: usable only because every text in the working set is about AI", hits=["outsourcing to India", "offshoring"], misses=[])
row("labor_automation", "unions", r"\b(?:unions?|unioniz\w*|strikes?\s+(?:over|against)|SAG[\s-]AFTRA)\b", "suggested",
    "'union' also matches 'European Union' and set unions in code: check the sample", hits=["the union fought AI", "SAG-AFTRA strike"], misses=["reunion"])

for term, pat in [
    ("bubble", r"\bbubble\b"),
    ("markets", r"\b(?:stock\s+market|stocks|share\s+prices?|investors?|investments?|valuations?|capex|market\s+(?:cap|crash|bubble|share)|wall\s+street|S&P)\b"),
    ("Nvidia", r"\bNvidia\b"),
    ("billionaires and CEOs", r"\b(?:billionaires?|CEOs?|shareholders?|tech\s+bros?|oligarch\w*)\b"),
    ("profits and prices", r"\b(?:profits?|profitab\w*|revenue|prices?|inflation|tariffs?)\b"),
]:
    row("economy_capitalism", term, pat, "kept")
row("economy_capitalism", "taxes", r"\btax(?:es|ed|ing|ation|payers?)?\b", "yours", hits=["tax the AI companies", "taxpayers fund it"], misses=["syntax error"])
row("economy_capitalism", "income", r"\b(?:incomes?|UBI|universal\s+basic\s+income)\b", "yours", hits=["UBI is the only answer", "universal basic income"], misses=[])
row("economy_capitalism", "inequality", r"\b(?:inequalit\w*|wealth\s+(?:gap|inequality|concentration|transfer)|the\s+(?:rich|wealthy|1\s?%)|working\s+class|ruling\s+class)\b",
    "yours", hits=["AI will widen inequality", "a wealth transfer to the rich", "the working class"], misses=["rich text"])
row("economy_capitalism", "competition between countries", r"\b(?:(?:AI|tech|chip)\s+(?:race|war)|(?:race|compet\w*)\s+(?:with|against)\s+China|(?:beat|beating|outcompet\w*)\s+China)\b",
    "yours", "Country competition only; bare 'competition' is mostly companies or models competing. China itself stays under military_security",
    hits=["the AI race with China", "we need to beat China", "chip war"], misses=["competition between models"])
row("economy_capitalism", "capitalism and the economy", r"\b(?:capitalis\w*|late[\s-]stage|socialis\w*|communis\w*|economy|economic\w*|recession|GDP)\b",
    "suggested", hits=["late-stage capitalism", "the economy is cooked", "a recession"], misses=[])

row("education", "students", r"\b(?:students?|pupils?)\b", "kept")
row("education", "teachers", r"\b(?:teachers?|professors?)\b", "kept")
row("education", "schools", r"\b(?:schools?|universit(?:y|ies)|colleges?|classroom)\b", "kept", "'old school' and 'school of thought' are false positives: rare")
row("education", "homework and cheating", r"\b(?:homework|cheat(?:ing)?\s+(?:on|in|at|with)|cheating|plagiar\w*|assignments?)\b", "kept")
row("education", "exams and grades", r"\b(?:exams?|grades|grading|lectures?|curriculum|syllab\w*|(?:college|university|CS|bachelor'?s|master'?s)\s+degrees?|Turnitin|GPTZero|AI\s+detect(?:ors?|ion)|academic\s+integrity)\b",
    "suggested", hits=["Turnitin flagged my essay", "AI detectors are useless", "a CS degree"], misses=["to some degree"])

# ---------------------------------------------------------------- Using AI
for term, pat, notes in [
    ("asked AI", r"\b(?:asked|ask|asking|used|use|using|tried)\s+(?:ChatGPT|chat\s?gpt|Claude|Gemini|Grok|Copilot|Perplexity|AI|an\s+AI|the\s+AI|Google\s+AI)\b", ""),
    ("AI says", r"\b(?:ChatGPT|Claude|Gemini|Grok|Copilot|Google\s+AI|AI)\s+(?:says|said|told\s+me|tells\s+me|wrote|gave\s+me|suggested|recommended)\b", ""),
    ("according to AI", r"\baccording\s+to\s+(?:ChatGPT|Claude|Gemini|Grok|Copilot|Google\s+AI|AI|the\s+AI)\b", ""),
    ("AI summaries", r"\bAI\s+(?:summary|summaries|overview|overviews|answer|search)\b", ""),
]:
    row("using_ai", term, pat, "kept", "Keyword tagging can't separate personal use (using_chatbots) from work use (working_with_ai): compare with the union of the two")
row("using_ai", "prompting", r"\b(?:prompts?|prompting|prompt\s+engineer\w*)\b", "yours",
    "'prompted' (= caused) left out", hits=["my prompt was", "prompting tips", "prompt engineering"], misses=["that prompted me to leave"])
row("using_ai", "quality of answers", "", "yours", "Moved to ai_capabilities as 'hallucinations' (commentary on what AI gets wrong)", include="no")

row("claude_coding", "coding tools", r"\b(?:Claude\s+Code|Cursor|Codex|Windsurf|GitHub|VS\s?Code|IDEs?|PRs?)\b", "suggested",
    "Case-sensitive (cursor, prs). 'Copilot' left out: also Microsoft's general assistant", cs="yes",
    hits=["Claude Code wrote it", "switched to Cursor", "open a PR"], misses=["move the cursor", "github"])
row("claude_coding", "coding", r"\b(?:coding|vibe[\s-]?cod\w*|(?:my|the|your|our|write|writing|lines\s+of)\s+code|codebases?|code\s+review\w*|pull\s+requests?|refactor\w*|debugg\w*|software\s+(?:engineer\w*|develop\w*)|programm(?:er|ers|ing))\b",
    "suggested", "Overlaps labor_automation when the text is about programmers' jobs: both are tagged, as the LLM may do",
    hits=["vibe coding is", "it rewrote my code", "software engineers are"], misses=["dress code", "code of conduct"])

row("companion_chatbots", "AI companions", r"\b(?:AI|chatbot|virtual|digital|robot)\s+(?:girlfriend|boyfriend|partner|companion|wife|husband)s?\b|\bcompanion\s+(?:app|bot|AI|chatbot)s?\b|\brelationships?\s+with\s+(?:an?\s+)?(?:AI|chatbot|bot|ChatGPT|Replika|Claude)\b", "kept")
row("companion_chatbots", "companion apps", r"\b(?:Character\.?\s?AI|c\.ai|Replika|Nomi|Kindroid|parasocial\w*|in\s+love\s+with\s+(?:an?\s+|my\s+)?(?:AI|chatbot|bot)|emotional(?:ly)?\s+(?:attach\w*|dependen\w*|bond\w*))\b",
    "suggested", "Brings back 'Replika': v2.1 dropped it because it inflated r/replika's issue share before ChatGPT, but for topics, r/replika's subject is companion chatbots",
    hits=["Character.AI addiction", "fell in love with an AI", "emotionally dependent"], misses=[])
row("companion_chatbots", "AI psychosis and sycophancy", r"\b(?:AI\s+psychosis|psychosis|sycophan\w*|delusions?\s+(?:about|that|from))\b", "moved", "From Mental health and companionship")
row("companion_chatbots", "loneliness", r"\blonel(?:y|iness)\b", "moved", "From Mental health and companionship")
row("companion_chatbots", "suicide", r"\bsuicid\w*", "moved", "From Mental health and companionship (chatbot suicide cases and lawsuits)")
row("companion_chatbots", "addiction", r"\baddict\w*", "moved", "From Mental health and companionship; 'addicted to this game' is a false positive")
row("health_medicine", "mental health and therapy", r"\b(?:mental\s+health|depression|therap(?:y|ist|ists)|anxiety\s+(?:disorder|attacks?))\b", "changed",
    "Mental health has no topic in codebook v1 (decision needed). Bare 'anxiety' and 'depress*' dropped: they mostly express the writer's own feelings ('this gives me anxiety'), which is emotion, not topic",
    hits=["using ChatGPT as a therapist", "mental health"], misses=["this gives me anxiety"])

# ---------------------------------------------------------------- AI content and creativity
row("ai_images_slop", "slop", r"\bslop\b", "moved", "From Slop and low-quality content")
row("ai_images_slop", "low effort", r"\blow[\s-]+effort\b", "changed", "'enshittification' moved to bots_social_media")
row("ai_images_slop", "deepfakes", r"\bdeep[\s-]?fakes?\b", "moved", "From Deepfakes and misinformation")
row("ai_images_slop", "fake media", r"\bfake\s+(?:videos?|images?|photos?|pictures?|news|audio|accounts?)\b", "moved", "From Deepfakes and misinformation")
row("ai_images_slop", "misinformation", r"\b(?:misinformation|disinformation|propaganda)\b", "moved", "From Deepfakes and misinformation: deceptive content")
row("ai_images_slop", "scams", r"\bscam\w*", "moved", "From Deepfakes and misinformation. No exact codebook home: closest is deceptive content")
row("ai_images_slop", "AI images and video", r"\b(?:AI[\s-]generated\s+(?:images?|videos?|photos?|pictures?|content|art)|image\s+generat\w*|Sora|Veo|Midjourney|DALL[\s-]?E|Stable\s+Diffusion|Nano\s+Banana)\b",
    "suggested", "Generator names are neutral between slop and AI art: check whether they should tag ai_art instead",
    hits=["AI-generated images everywhere", "Sora videos", "made with Midjourney"], misses=[])
row("ai_images_slop", "AI porn", r"\b(?:AI\s+porn|deepnude\w*|nudif\w*|undress(?:ing)?\s+(?:app|bot|AI)s?|non[\s-]?consensual\s+(?:images?|imagery|porn|deepfakes?))\b",
    "suggested", hits=["nudify apps", "non-consensual imagery"], misses=[])

for term, pat in [
    ("artists", r"\b(?:artists?|artwork|illustrators?)\b"),
    ("AI art", r"\bAI[\s-]+art\b"),
    ("copyright", r"\b(?:copyright\w*|plagiar\w*)\b"),
    ("theft", r"\b(?:art\s+theft|stolen\s+(?:art|artwork|work|data|content|images?)|steal(?:s|ing)?\s+(?:art|artwork|from\s+artists|(?:our|their|my)\s+(?:art|work|style))|plagiarism\s+machine)\b"),
    ("training data", r"\btraining\s+data\b"),
    ("creative work", r"\b(?:creatives|writers?|musicians?|voice\s+actors?|illustrators?|authors\s+(?:and|whose)|novelists?)\b"),
]:
    row("ai_art", term, pat, "kept")
row("ai_art", "drawing and style", r"\b(?:drawing|draw\s+(?:it|this|that)|paint(?:ing|ings|er|ers)|fan\s?art|commissions?|in\s+the\s+style\s+of|Ghibli|creativity)\b",
    "suggested", hits=["learn drawing instead", "Ghibli filter", "in the style of"], misses=[])

row("video_music_games", "music", r"\b(?:music|songs?|albums?|Suno|Udio|Spotify)\b", "suggested", hits=["AI music on Spotify", "Suno songs"], misses=[])
row("video_music_games", "games", r"\b(?:video\s+games?|gaming|gamers?|game\s+(?:dev\w*|studios?|industry|assets?)|indie\s+games?|Steam)\b",
    "suggested", "Bare 'game' left out ('game changer')", hits=["AI in video games", "game devs using AI"], misses=["a game changer"])
row("video_music_games", "film and TV", r"\b(?:movies?|films?|Hollywood|animation|anime|TV\s+shows?|Netflix|(?:film|movie|Hollywood)\s+actors?)\b",
    "suggested", "Bare 'actors' left out ('bad actors')", hits=["AI in Hollywood", "anime"], misses=["bad actors"])

row("bots_social_media", "spam and bots", r"\b(?:spam\w*|bot\s+accounts?|bots)\b", "moved", "From Slop and low-quality content")
row("bots_social_media", "dead internet", r"\bdead\s+internet\b", "moved", "From Slop and low-quality content")
row("bots_social_media", "enshittification", r"\benshittif\w*", "moved", "Split from 'low effort'")
row("bots_social_media", "platforms and AI posts", r"\b(?:AI[\s-]generated\s+(?:posts?|comments?|replies)|karma[\s-]farm\w*|bot\s+farms?|social\s+media|Facebook|Instagram|TikTok|YouTube|Twitter|influencers?|engagement\s+bait)\b",
    "suggested", "Bare 'Reddit' left out: very common in passing",
    hits=["karma farming bots", "Facebook is AI slop now", "social media"], misses=[])

# ---------------------------------------------------------------- AI industry and technology
row("ai_companies_models", "AI companies and labs", r"\b(?:AI\s+(?:labs?|companies|firms|startups?)|frontier\s+(?:labs?|models?)|big\s+tech|model\s+releases?|new\s+(?:model|version)s?|open[\s-]?(?:source|weights?)|funding\s+rounds?|IPO|(?:GPT|Claude|Gemini|Grok|Llama)[\s-]?\d[\w.]*)\b",
    "suggested", "Replaces the 50 rows copied from the AI keyword dictionary (decision needed: see notes in chat)",
    hits=["AI companies are", "open-weight models", "Claude 4.5 is", "new model release"], misses=[])
row("ai_companies_models", "company names", r"\b(?:OpenAI|Anthropic|DeepMind|xAI|Meta\s+AI|Microsoft|Mistral|DeepSeek|Perplexity|Hugging\s?Face|Stability\s+AI)\b",
    "suggested", "Most are also AI filter keywords, so outside the AI communities this is close to circular: included for the first run; drop if the topic fires on nearly everything",
    hits=["OpenAI announced"], misses=[])
row("ai_companies_models", "company leaders", r"\b(?:Sam(?:uel)?[\s-]+Altman|Altman|Dario[\s-]+Amodei|Amodei|Demis[\s-]+Hassabis|Jensen[\s-]+Huang|Satya[\s-]+Nadella|Mark[\s-]+Zuckerberg|Zuckerberg|Ilya[\s-]+Sutskever|Mustafa[\s-]+Suleyman|Greg[\s-]+Brockman)\b",
    "suggested", "Musk stays under national_politics", hits=["Altman lied", "Zuckerberg's AI"], misses=[])

row("ai_capabilities", "capabilities and limits", r"\b(?:capabilit\w*|hallucinat\w*|confidently\s+wrong|benchmarks?|reasoning\s+models?|context\s+windows?|stochastic\s+parrots?|(?:fancy\s+)?autocomplete|next[\s-]token|trained\s+on|training\s+(?:runs?|compute)|scaling\s+laws?)\b",
    "suggested", "Includes your 'quality of answers' (hallucinations, confidently wrong)",
    hits=["it hallucinates constantly", "just fancy autocomplete", "benchmarks are gamed"], misses=[])
row("agi", "AGI and superintelligence", r"\b(?:(?-i:AGI|ASI)|artificial\s+general\s+intelligence|superintelligen\w*|singularity|intelligence\s+explosion|recursive\s+self[\s-]improvement)\b",
    "suggested", "Superintelligence moved here from Safety. AGI and ASI case-sensitive (adjusted gross income in tax talk is lower-case or spelled out)",
    hits=["AGI by 2027", "the singularity is near"], misses=[])

for term, pat, st, notes in [
    ("existential risk", r"\b(?:existential\s+(?:risk|threat)|extinction|x-risk|p\(doom\))\b", "moved", "From Safety and existential risk"),
    ("alignment", r"\b(?:AI\s+alignment|alignment\s+(?:problem|research|team|tax)|misaligned|aligned\s+AI)\b", "moved", "From Safety and existential risk"),
    ("doom", r"\bdoom\w*", "moved", "From Safety and existential risk; 'doomscrolling' is a false positive"),
    ("takeover", r"\b(?:skynet|terminator|rogue\s+AI|kill\s+(?:us|everyone|humanity))\b", "moved", "From Safety and existential risk"),
]:
    row("humans_vs_machines", term, pat, st, notes)
row("humans_vs_machines", "humanity and robots", r"\b(?:humanity|human\s+race|mankind|robots?|robotics|humanoids?|AI\s+safety|control\s+problem|pause\s+AI)\b",
    "suggested", hits=["the end of humanity", "humanoid robots", "AI safety"], misses=[])

row("ai_consciousness", "AI consciousness", r"\b(?:conscious(?:ness)?|sentien\w*|sentient|self[\s-]aware\w*|anthropomorphi\w*|qualia|(?:has|have)\s+(?:feelings|emotions|a\s+mind)|(?:is|it'?s)\s+alive|AI\s+rights|moral\s+(?:status|patienthood)|model\s+welfare)\b",
    "yours", "'self-conscious' and 'environmentally conscious' are false positives; 'soul' left out (common in art debates: 'no soul')",
    hits=["LLMs aren't conscious", "is it sentient", "stop anthropomorphizing"], misses=["soulless"])

# ---------------------------------------------------------------- Politics, law and society
for term, pat in [
    ("Trump", r"\bTrump\w*"),
    ("Biden and Harris", r"\b(?:Biden|Kamala|Harris)\b"),
    ("other politicians", r"\b(?:Vance|Newsom|DeSantis|Sanders|AOC|Ocasio|Schumer|Pelosi|McConnell|Hochul|Youngkin|Shapiro)\b"),
    ("Congress", r"\b(?:Congress\w*|Senate|senators?|lawmakers?|politicians?)\b"),
]:
    row("national_politics", term, pat, "kept")
row("national_politics", "parties", r"\b(?:Democrats?|Republicans?|GOP|MAGA|Dems?|liberals?|conservatives?|left[\s-]?wing|right[\s-]?wing)\b", "changed",
    "'Libs' dropped: in coding communities 'libs' means software libraries", hits=["Republicans want"], misses=["python libs"])
row("national_politics", "Musk and DOGE", r"\b(?:Musk|Elon|DOGE)\b", "kept", "In AI communities many Musk mentions are about xAI and Grok")
row("national_politics", "election interference", r"\b(?:election|voter)\s+(?:interference|manipulation|fraud)\b", "moved", "From Deepfakes and misinformation")
row("national_politics", "elections and government", r"\b(?:elections?|vot(?:e|es|ed|ing|ers?)|political\s+campaigns?|campaign\s+(?:ads?|trail)|presiden(?:t|ts|tial)|White\s+House|administration|governors?|midterms?|politics|political)\b",
    "suggested", "'upvote' and 'downvote' don't match", hits=["AI in the midterms", "the White House", "political ads"], misses=["upvote this"])

for term, pat in [
    ("regulation", r"\b(?:regulat\w*|deregulat\w*)\b"),
    ("legislation", r"\b(?:legislat\w*|bills?\s+(?:to|that|would)|executive\s+order|moratorium|preempt\w*)\b"),
    ("courts and lawsuits", r"\b(?:lawsuits?|sued|sues|suing|court\s+(?:case|ruling|order)|judges?\s+(?:ruled|rules|blocked)|antitrust|class\s+action)\b"),
    ("AI Act", r"\bAI\s+Act\b"),
]:
    row("law_regulation", term, pat, "kept")
row("law_regulation", "bans", r"\b(?:ban(?:s|ned|ning)?\s+(?:on\s+)?(?:AI|ChatGPT|deepfakes?|data\s+cent(?:er|re)s?|chatbots?|generative|it)|(?:AI|chatbot|deepfake|state|federal)\s+bans?)\b", "changed",
    "Bare 'ban' dropped: 'banned from r/...' is common on Reddit", hits=["ban AI art", "a state ban on"], misses=["I got banned from that sub"])
row("law_regulation", "laws and legality", r"\b(?:laws?|illegal\w*|legally|legality|lawyers?|attorneys?|FTC|Supreme\s+Court)\b", "suggested",
    "'Moore's law' is a false positive", hits=["it should be illegal", "new AI laws"], misses=[])

for term, pat in [
    ("data centres", r"\bdata[\s-]?cent(?:er|re)s?\b"),
    ("electricity", r"\b(?:electricity|electric\s+bills?|power\s+bills?|utility\s+(?:bills?|rates?))\b"),
    ("energy and grid", r"\b(?:energy\s+(?:use|usage|consumption|demand|costs?|prices?|bills?|needs)|power\s+grid|electric(?:al)?\s+grid|the\s+grid|power\s+plants?|power\s+(?:use|usage|consumption|demand))\b"),
    ("water", r"\b(?:water\s+(?:use|usage|consumption|supply|supplies|shortages?|bills?|rights|table)|(?:drinking|fresh|clean)\s+water|gallons\s+of\s+water|(?:uses?|using|consumes?|drinks?|wastes?)\s+(?:so\s+much\s+|a\s+lot\s+of\s+|more\s+)?water)\b"),
    ("nuclear", r"\bnuclear\b"),
    ("climate", r"\b(?:climate\s+change|climate\s+impact|carbon|emissions|environmental\s+(?:impact|cost|damage)|environment(?:al)?ly\s+(?:damaging|destructive))\b"),
]:
    row("data_centers", term, pat, "kept")
row("data_centers", "siting and power", r"\b(?:hyperscale\w*|gigawatts?|megawatts?|ratepayers?|rezon\w*|zoning|substations?|transmission\s+lines?|Stargate)\b",
    "suggested", hits=["a gigawatt campus", "the rezoning vote"], misses=[])

for term, pat in [
    ("privacy", r"\bprivacy\b"),
    ("surveillance", r"\b(?:surveillance|surveil\w*|Palantir|facial\s+recognition|spying|mass\s+tracking|location\s+tracking)\b"),
    ("personal data", r"\b(?:personal\s+data|users?'?\s+data|data\s+privacy|data\s+collection|your\s+data)\b"),
]:
    row("privacy_surveillance", term, pat, "kept")
row("privacy_surveillance", "data use and tracking", r"\b(?:GDPR|data\s+(?:breach|leak)\w*|biometric\w*|license\s+plate\s+readers?|Flock\s+(?:cameras?|Safety)|train(?:s|ing|ed)?\s+on\s+(?:our|your|my|users?'?)\s+(?:data|chats|conversations))\b",
    "suggested", hits=["they train on your chats", "a data breach", "Flock cameras"], misses=[])

for term, pat in [
    ("doctors and patients", r"\b(?:doctors?|nurses?|patients|physicians?|clinicians?)\b"),
    ("healthcare", r"\b(?:health\s*care|medical|medicine|diagnos\w*|hospitals?)\b"),
    ("insurance", r"\b(?:health\s+insurance|insurers?|insurance\s+(?:companies|company|claims?|denials?))\b"),
]:
    row("health_medicine", term, pat, "kept")
row("health_medicine", "self-diagnosis and discovery", r"\b(?:self[\s-]diagnos\w*|symptoms|WebMD|drug\s+discovery|AlphaFold|protein\s+folding|cancer|radiolog\w*|MRIs?|X[\s-]rays?|FDA|clinical\s+trials?)\b",
    "yours", hits=["ChatGPT diagnosed my symptoms", "AlphaFold", "radiologists"], misses=[])
row("disability_accessibility", "AI for accessibility, disability", r"\b(?:disab\w*|accessib\w*|ableis\w*|ADHD|autis\w*|dyslexi\w*|neurodivergen\w*|chronic(?:ally)?\s+ill\w*|screen\s+readers?|wheelchair\w*|(?:blind|deaf)\s+(?:people|users?|person)|visually\s+impaired|hard\s+of\s+hearing)\b",
    "yours", "Moved from Health and medicine: separate topic in the codebook. 'accessible' also matches 'AI makes art accessible', which is part of the accessibility debate",
    hits=["I have ADHD and ChatGPT helps", "calling it ableist", "screen readers"], misses=[])

for term, pat in [
    ("military", r"\b(?:military|Pentagon|Department\s+of\s+(?:Defense|War)|DoD|armed\s+forces)\b"),
    ("weapons and war", r"\b(?:weapons?|drones?|warfare|arms\s+race|wars?\s+(?:in|on|with|against)\s+(?:Ukraine|Russia|Iran|Israel|Gaza|China|Taiwan|Venezuela|terror))\b"),
    ("China", r"\b(?:China|Chinese|CCP|Beijing)\b"),
    ("national security", r"\bnational\s+security\b"),
]:
    row("military_security", term, pat, "kept")
row("military_security", "cybersecurity", r"\b(?:cyber\w*|hackers?|hacking|malware|ransomware|zero[\s-]days?|espionage)\b", "yours",
    "'exploit' left out (exploiting workers)", hits=["cyberattacks with AI", "hackers used Claude"], misses=["life hack"])
row("military_security", "AI weapons and geopolitics", r"\b(?:autonomous\s+weapons?|killer\s+robots?|defen[cs]e\s+(?:contractors?|industry|tech)|Anduril|export\s+controls?|chip\s+(?:bans?|exports?|smuggling)|Taiwan|Russia\w*|Iran\w*|Israel\w*|Gaza|Ukrain\w*)\b",
    "yours", "Includes your AI drones (drones are already under 'weapons and war')", hits=["autonomous weapons", "export controls on chips", "Russia"], misses=[])

row("pro_anti_debate", "pro- and anti-AI", r"\b(?:antis|anti[\s-]?AI(?:\s+(?:people|crowd|folks|mob))?|pro[\s-]?AI|AI\s+(?:haters?|defenders?|supporters?|critics?|evangelists?)|luddites?|neo[\s-]?luddites?|aiwars|r/antiai|r/aiwars|r/defendingaiart)\b",
    "suggested", "'anti-AI' alone is also an AI filter term (antiai), so check the share it contributes",
    hits=["the antis are at it again", "pro-AI people", "luddites"], misses=["antiseptic"])

# The clanker topic in the codebook is *discussion of* slurs. Using the slur is the anti_ai_insult flag, so these terms
# are compared with the LLM's flag, not with the clanker_slurs topic.
row("flag_anti_ai_insult", "AI slurs", r"\b(?:clankers?|AI\s+bros?|aibros?|prompt(?:ers|\s+monkeys?)|prompter)\b",
    "changed", "Was 'clanker(s)' under Slop, not included. Compare with the LLM's anti_ai_insult flag. 'tech bros' stays under economy (not AI-specific)",
    hits=["clankers everywhere", "AI bros", "prompters"], misses=["a prompt"])

# ---------------------------------------------------------------- write and test
def norm(p, cs):
    return p if cs == "yes" else f"(?i:{p})"

fails = []
for r in R:
    if not r["pattern"]:
        continue
    p = norm(r["pattern"], r["case_sensitive"])
    try:
        pc.match_substring_regex(pa.array(["x"]), p)
    except Exception as e:
        fails.append((r["term"], "COMPILE", str(e)[:120])); continue
    if r["_hits"]:
        got = pc.match_substring_regex(pa.array(list(r["_hits"])), p).to_pylist()
        fails += [(r["term"], "MISSED", t) for t, g in zip(r["_hits"], got) if not g]
    if r["_misses"]:
        got = pc.match_substring_regex(pa.array(list(r["_misses"])), p).to_pylist()
        fails += [(r["term"], "FALSE HIT", t) for t, g in zip(r["_misses"], got) if g]

REMAP = {"video_music_games": "ai_art_entertainment", "ai_art": "ai_art_entertainment",
         "agi": "agi_existential_risk", "humans_vs_machines": "agi_existential_risk",
         "flag_anti_ai_insult": "anti_ai_slurs"}
LLM = {"using_ai": "using_chatbots|working_with_ai", "ai_art_entertainment": "ai_art|video_music_games",
       "agi_existential_risk": "agi|humans_vs_machines", "anti_ai_slurs": "clanker_slurs|flag:anti_ai_insult"}
for r in R:
    r["issue"] = REMAP.get(r["issue"], r["issue"])
    r["llm_topics"] = LLM.get(r["issue"], r["issue"])
    if r["issue"] == "anti_ai_slurs":
        r["notes"] = ("Own keyword category (was 'clanker(s)' under Slop, not included). Compare with the LLM's anti_ai_insult flag "
                      "(use of a slur) and its clanker_slurs topic (discussion of slurs). 'tech bros' stays under economy (not AI-specific)")
cols = ["issue", "llm_topics", "term", "pattern", "case_sensitive", "include", "status", "notes"]
with open("issues_v3_draft.csv", "w", encoding="utf-8-sig", newline="") as fh:
    w = csv.DictWriter(fh, fieldnames=cols, extrasaction="ignore")
    w.writeheader(); w.writerows(R)

import collections
print("rows", len(R), "| tests", sum(len(r["_hits"]) + len(r["_misses"]) for r in R))
print(collections.Counter(r["status"] for r in R))
print("topics:", sorted({r["issue"] for r in R if r["include"] == "yes"}))
print("FAILS:", fails or "none")
