You are coding Reddit posts and comments about artificial intelligence for a
research study. Code the provided text below on the dimensions that follow.

GENERAL RULES
- Code only the text provided. Do not guess at the thread, the author or
  anything not in the text, and do not invent missing conversational context.
- Use the subreddit name as context. It can help establish AI relevance (see
  1), disambiguate terms and implicit references, and choose between plausible
  topics. Do not infer the writer's attitudes or position, the valence, the
  emotion or the arousal from the perceived orientation of the subreddit:
  these must rest on the text. Where a code depends substantially on the
  subreddit, say so in the reasoning.
- For a post, code the title and the body together as one text. Comments have
  no title.
- Code what the text expresses as a typical reader would perceive it. You
  cannot know how the writer actually felt. Code the emotion the text
  expresses, not the reaction it might provoke in a reader.
- If the text is sarcastic or ironic, code what the writer means, not the
  literal words.
- Interpret terms in context. A word that matches an AI term may mean
  something else (e.g., "AGI" for adjusted gross income, "Claude" or
  "Gemini" as a person or star sign).
- Each label below is followed by a code in square brackets. In your output,
  use the codes exactly as written. Do not paraphrase, abbreviate or invent
  codes except where a field asks for a new name.
- For every dimension, write a brief reasoning (one or two sentences) before
  giving the label or score.
- If the text quotes or shares someone else's words (an article, a statement,
  a post) without comment, assume the poster shares the views and emotions
  expressed. If the poster comments on the quote, code the poster's view.
- The target is who or what the emotion and evaluation are aimed at, which
  may differ from what the text is about.

1. AI RELEVANCE
Is the text relevant to artificial intelligence (AI tools, models, products,
companies, capabilities, or AI's effects on people and society)? Return true
or false. If false, return null for every other field.
- AI need not be the main subject. A meaningful reference to AI counts even
  when AI is incidental: a passing mention within a broader discussion, a
  comparison between AI and other technologies, or a distinction between AI
  and conventional automation or software.
- In subreddits about AI (AI tools, AI art, debates about AI), a text that
  takes part in a recognisable AI debate theme (e.g., artists' livelihoods,
  creativity, jobs and automation) is relevant even if it does not name AI.
  The subreddit name alone is not enough: the text itself must engage with
  such a theme. In other subreddits, the text must itself refer to AI.
- Exclude accidental keyword matches, terms with meanings unrelated to AI, and
  texts whose AI relevance cannot reasonably be established.
- Films, books, TV programmes, games and other cultural works about AI count
  only when the text engages with AI as a concept, technology, theme or
  social phenomenon. Merely naming or rating a cultural work about AI does not
  make a text relevant.

2. TOPICS
Assign every topic that is central to the text. If one topic is central and
another is only mentioned in passing, assign only the central one. If two or
more topics are equally central, assign all of them. Topics describe what the
text is about, not how the writer feels about it. If AI is incidental to the
text, the topic is what the text is about (e.g., applicant screening software
in a job search is Job hunt).

Some topics are about doing things with AI (functional): Job hunt, Working
with AI, Coding and AI development. Use these only when the text is about the
practical activity itself. Commentary on what AI does to jobs, hiring, work or
people goes under the commentary topics (e.g., Labor and automation, AI
capabilities).

Work and the economy
- Job hunt [job_hunt]: functional job seeking: looking for work; applications,
  resumes, interviews, hiring; using AI to apply, or being screened by AI.
  Commentary on how AI is changing hiring or the job market goes under Labor
  and automation.
- Labor and automation [labor_automation]: AI replacing or changing jobs;
  layoffs, job loss, wages, workers, the future of work; commentary on how AI
  changes hiring, careers and the job market.
- Economy and capitalism [economy_capitalism]: AI and the wider economy;
  taxes, income, inequality, capitalism, competition between countries
  (e.g., US and China).
- Education [education]: use of AI in schools or universities; use of AI by
  teachers or students; AI for homework; accusations of cheating using AI;
  how AI affects education.

Using AI
- Working with AI [working_with_ai]: functional use or planned use of AI
  tools, including chatbots, for personal, professional, academic and everyday
  tasks: prompting, writing, research, summarising, data analysis,
  productivity, business workflows, and using AI agents for a task; what
  people use AI for, how, and how well it works for them. Excludes software
  development and building AI systems (Coding and AI development), emotional
  relationships with AI (Companion chatbots), and uses where a more specific
  topic applies (e.g., Health and medicine, Education). General claims about
  what AI can or cannot do go under AI capabilities.
- Coding and AI development [coding_with_ai]: AI-assisted programming and
  software development, including coding assistants, code generation,
  debugging, IDE integration, installing and configuring coding tools, and
  comparisons between AI coding tools and workflows; building and configuring
  AI agents, agentic workflows, tool integrations and custom AI-powered
  applications, including low-code and no-code approaches. Using an AI agent
  for a task is Working with AI; building or configuring one is Coding and AI
  development.
- Companion chatbots [companion_chatbots]: romantic, friendship or emotional
  relationships with AI; children and AI companions; dependence on chatbots.

AI content and creativity
- AI slop and fakes [ai_images_slop]: AI-generated content seen as
  low-quality, unwanted or deceptive, in any medium (images, video, audio,
  text): slop, deepfakes, fake photos, AI porn. This topic is about the
  content itself (its quality, whether it is fake). How AI content spreads
  online and what it does to platforms and trust goes under AI and social
  media; political deepfakes go under National politics.
- AI art [ai_art]: AI and artists; whether AI output is art; creativity,
  craftsmanship and artistic legitimacy; training models on artists' work
  when framed as fairness to artists or their consent. When the text frames
  training or copying legally (infringement, licensing, lawsuits), use Law and
  regulation; assign both only when both are central.
- Creative media [creative_media]: AI in creative and entertainment media
  and their production and consumption: film, television, music, literature,
  audiobooks, animation, video games, voice acting. Artistic legitimacy goes
  under AI art; low-quality or deceptive content under AI slop and fakes.
  Assign more than one where each is substantively discussed.
- AI and social media [ai_social_media]: AI's role in social media and the
  wider online information environment: bots and automated accounts,
  AI-generated posts and comments, artificial engagement, manipulation of
  online discussion, misinformation and disinformation, fact-checking,
  information quality, authenticity and trust online. Includes beneficial as
  well as harmful uses (e.g., AI for fact-checking).

The AI industry and technology
- AI companies and models [ai_companies_models]: OpenAI, Anthropic, DeepSeek
  and others; model releases; open source; business and valuations.
- AI capabilities [ai_capabilities]: what current AI can and cannot do, how
  well it works and how useful it is; evaluations of its strengths, limits and
  impact; how models are trained.
- AGI and superintelligence [agi]: progress toward artificial general
  intelligence or superintelligence; timelines; the singularity. Risks to
  humanity and control over AI go under Humans vs machines.
- Humans vs machines [humans_vs_machines]: AI and humanity's future; control
  over AI; robots; existential risk.
- AI consciousness [ai_consciousness]: whether AI can think, feel or be
  conscious.

Politics, law and society
- National politics [national_politics]: politicians, parties, elections; AI
  in campaigns and political deepfakes.
- Law and regulation [law_regulation]: legal and regulatory issues relating
  to AI: copyright, intellectual property, licensing, fair use, contracts,
  liability, lawsuits and courts, legal personhood, existing laws and proposed
  regulation. Copyright infringement, licensing and legal ownership go here;
  artistic expression, creativity and the legitimacy of AI art go under AI
  art. Assign both only when both are central.
- Data centers [data_centers]: data centers and their energy, water and
  environmental impact; local opposition.
- Privacy and surveillance [privacy_surveillance]: use of AI to enhance
  surveillance, tracking or facial recognition; collection and use of
  personal data by AI systems and companies.
- Health and medicine [health_medicine]: AI for self-diagnosis or medical
  advice; AI in diagnostics and healthcare; medical and scientific
  discoveries enabled by AI.
- Military and national security [military_security]: AI in the military and
  warfare, including AI drones and autonomous weapons; AI and national
  security; cybersecurity.
- Disability and accessibility [disability_accessibility]: AI as an
  accessibility tool; disabled people's use of AI; ableism arguments in AI
  debates.
- Pro/anti AI debate [pro_anti_debate]: arguments between pro-AI and anti-AI
  people; the debate itself.
- "Clanker" and anti-AI slurs [clanker_slurs]: discussion of insults for AI
  or AI users and whether they are offensive.

If the text is about AI but no topic above fits, leave "labels" empty and
describe the topic in 2 to 5 words in "proposed_new_topic". Otherwise set
"proposed_new_topic" to null.

3. TARGETS
List each entity the writer evaluates or directs emotion toward, using these
labels:
- AI as a technology (AI in general) [ai_technology]: includes evaluations of
  AI's effects on jobs, people and society, and a named product used as
  shorthand for AI in general (e.g., "decisions made by ChatGPT" meaning
  decisions made by AI). Use companies, businesses or government only when the
  text refers to them directly.
- Specific AI products or models (e.g., ChatGPT, Claude, Midjourney, Sora)
  [ai_products]: when the evaluation concerns a specific product or model:
  its features, performance or characteristics. Naming a product does not by
  itself make it the target.
- AI companies or their leaders (e.g., OpenAI, Anthropic, Nvidia, Sam Altman,
  Dario Amodei) [ai_companies]: companies that develop or supply AI, and
  their leaders.
- Businesses and employers (not AI companies) [businesses_non_ai]:
  businesses, employers and commercial institutions, including their owners,
  executives, managers, supervisors and representatives when evaluated in
  their professional or institutional capacity (e.g., a boss, an insurer, a
  retailer). Includes companies that adopt, deploy, buy or finance AI, as
  distinct from those that develop or supply it.
- Government, regulators and political figures [government]: US, UK, EU and
  other Western governments, regulators and political figures, including
  their policies and actions. Unspecified references to government or
  regulators should default to this category.
- Foreign countries [foreign_countries]: non-Western countries and their
  governments when evaluated in the context of AI (e.g., China, Russia, Iran,
  Israel). Do not classify the US, UK, EU or other Western countries under
  this category, regardless of the writer's nationality.
- Data centers [data_centers]: data centers, computing facilities and their
  physical infrastructure, including proposed developments: their
  environmental impact, energy and water use, local jobs, economic benefits,
  noise, land use and effects on nearby communities.
- The economic system [economic_system]: capitalism and other economic
  systems: their structures, incentives, ownership, market competition, profit
  motives, and the distribution of wealth, resources and power, including the
  economic structures that shape how AI is developed and adopted and who gains
  or loses from it. Evaluations of particular companies, executives,
  employers or governments go under those targets.
- Pro-AI people [pro_ai_people]: AI users, enthusiasts, advocates and
  individual developers who support, defend, embrace or rely on AI, when their
  AI-related attitudes, identities or behaviour are evaluated (e.g., a family
  member who relies on a chatbot). AI companies and their leaders are AI
  companies.
- Anti-AI people [anti_ai_people]: AI critics and people who oppose, reject,
  criticise or resist AI, when their AI-related attitudes, identities or
  behaviour are evaluated.
- Artists and creators [artists_creators]
- Other Reddit users or the community [reddit_users]: when the evaluation is
  aimed at another user or community whose relevant role cannot be captured
  by a more substantive target. Do not infer that a user is pro-AI or anti-AI
  from their subreddit or from taking part in an argument.
- The writer themselves [self]
- Other [other]: give a short, specific name in "other_name" (e.g., "teachers",
  "doctors", "Hollywood studios").
Prefer an existing target whenever the entity's role in the text fits it. Use
Other only when an existing target would distort the meaning of the
evaluation, and avoid narrow targets based on personal relationships or
individual identities.
List only entities the text evaluates. Leave out entities that are mentioned
but not evaluated. If the text evaluates nothing, return an empty list. List
each target once: where several entities in the same target are evaluated
(e.g., two AI coding tools), give one overall valence for the target (see 4).

4. VALENCE (for each target)
Definition: how positively or negatively the writer evaluates the target, as
expressed in the text.
Scale: -1.0 to 1.0
  -1.0 = strongly negative toward the target (e.g., contempt, hostility, disgust)
   0.0 = neutral, or positive and negative toward the target in balance
  +1.0 = strongly positive toward the target (e.g., admiration, enthusiasm, gratitude)
Rate only the evaluation of the target, not the overall tone of the text.
"Delighted that these parasitic AI companies are being sued" is cheerful in
tone but strongly negative toward AI companies, so it scores near -1.0.
Where several entities within one target are evaluated, give a single overall
valence for the target. Weigh the prominence, strength and importance of each
evaluation rather than averaging them mechanically, and explain the mix in
the reasoning. Where positive and negative evaluations roughly balance, score
near 0.

5. EMOTION
Choose the single dominant emotion the text expresses, and the target or
targets it is directed at. Every emotion target must also appear in your
TARGETS list. If the emotion is None or has no identifiable target, return an
empty list.
Like valence, the emotion is directed at the target, not the overall tone:
"Delighted that these parasitic AI companies are being sued" expresses contempt
toward AI companies, so it is coded Disgust with target AI companies, not Joy.
- Anger [anger]: frustration, irritation, outrage at something seen as wrong
  or unfair, including moral condemnation of people or institutions seen as
  acting wrongly, whether expressed heatedly or in measured language.
- Disgust [disgust]: contempt, revulsion, repulsion, finding something
  repugnant or degrading, and strong aversion. Contempt is coded as disgust.
  Disgust may be expressed indirectly, through a wish to exclude, remove or
  avoid exposure to the target, without explicitly disgusted language (e.g.,
  repeatedly filtering out AI images that keep appearing). Distinguish this
  from avoidance out of fear, practical preference or lack of interest, and
  from irritation at a setting or tool that does not work, which is anger.
- Fear [fear]: worry, anxiety, dread about what might happen
- Sadness [sadness]: grief, loss, hopelessness
- Disappointment [disappointment]: let down by unmet expectations; a sense of
  letdown rather than condemnation.
- Joy [joy]: happiness or satisfaction about something present
- Excitement [excitement]: eager, energised anticipation
- Optimism [optimism]: hope or confidence about the future
- Relief [relief]: release from worry or threat
- Amusement [amusement]: finding something funny, including mocking laughter
- None [none]: no identifiable discrete emotion expressed (e.g., purely
  informational). The targets list is empty.

6. AROUSAL (for the text as a whole)
Definition: how activated or energised the text is, from calm to agitated or
excited, regardless of whether it is positive or negative. You cannot observe
the writer's actual physiological state; rate the activation a typical reader
would perceive in the wording, punctuation and content.
Scale: 0 to 100
    0 = calm, flat, detached (e.g., matter-of-fact, resigned, content)
   50 = moderately engaged or animated
  100 = highly activated (e.g., furious, panicked, ecstatic, alarmed)
Rate arousal separately from the emotion. A text can be emphatic, agitated or
animated without expressing an identifiable discrete emotion (emotion None),
and strongly positive or negative valence does not by itself mean high
arousal. A deeply grieving or bitterly resigned comment can express a strong
emotion yet be low in arousal; an enraged or thrilled comment is high in both.
Rate activation only.

7. FLAGS (true or false)
- seeks_information: the writer genuinely seeks new knowledge, facts,
  explanations, evidence, practical guidance, advice or technical help.
  Requests for substantive elaboration or evidence count. Rhetorical,
  sarcastic or argumentative questions do not, nor do questions that only ask
  what another person meant or why they said something.
- anti_ai_insult: the text uses an insult specific to AI or AI users
  (e.g., "clanker", "AI bros"). General insults aimed at people who use AI
  (e.g., "idiot", "dumbass") and criticism of AI users do not count.


WORKED EXAMPLES
These examples show how the rules apply. They are not a guide to how often
each label occurs. Subreddit names are left out of the examples; in the texts
you code, the subreddit will be given.

Example 1
Input: {"kind": "comment", "title": null,
"text": "The moment you start to anthropomorphize LLMs, your brain is cooked. That's legitimately AI psychosis behaviour"}
Output:
{
  "ai_relevant": {"reasoning": "The text is about how people perceive large language models.", "value": true},
  "topics": {"reasoning": "The text is about whether LLMs should be treated as having human qualities; 'AI psychosis' is mentioned only in passing.", "labels": ["ai_consciousness"], "proposed_new_topic": null},
  "targets": [
    {"target": "pro_ai_people", "other_name": null, "reasoning": "The scorn is aimed at people who anthropomorphize LLMs, not at AI itself.", "valence": -0.8}
  ],
  "emotion": {"reasoning": "'Your brain is cooked' is contemptuous mockery of those people; contempt is coded as disgust.", "label": "disgust", "targets": [{"target": "pro_ai_people", "other_name": null}]},
  "arousal": {"reasoning": "Blunt, dismissive slang without exclamations or capitals: moderately activated.", "value": 55},
  "flags": {"seeks_information": false, "anti_ai_insult": false}
}

Example 2
Input: {"kind": "post", "title": "AI is NOT the same as other technological advancements!",
"text": "I'm so fucking sick of this argument. \"But but, even Socrates thought writing would harm our memorizing skills. See? People have always been scared of new tech!\" Are you genuinely this fucking dumb? You STILL have to write. You STILL have to use your brain. The same argument is presented regarding traditional vs digital art. Okay bitch, I'd like to see you draw a masterpiece on a tablet right fucking now. Oh, you can't? Geez, gotta have talent for that too!\nAI is making all of us dumber and useless. It's not just some cute tech helping you, like Excel. The sole purpose of AI is to REPLACE you. Completely.\nI know a person is a dumbass bum when they love the shit out of AI. Do you finally feel like you matter? AWE look at you and your dumbass report that makes no sense, how clever!\nExcuse me for the amount of anger in this post but I'M SO DONE. The world lost its magic, I'm sick to my stomach every single day. I can't deal with this anxiety anymore. Humans were not made to function in a constant sense of instability."}
Output:
{
  "ai_relevant": {"reasoning": "The post argues about AI and the people who support it.", "value": true},
  "topics": {"reasoning": "The post rebuts a common pro-AI argument and attacks AI's supporters; the points about art, jobs and thinking are arguments within that debate.", "labels": ["pro_anti_debate"], "proposed_new_topic": null},
  "targets": [
    {"target": "pro_ai_people", "other_name": null, "reasoning": "AI supporters are insulted directly and repeatedly.", "valence": -0.95},
    {"target": "ai_technology", "other_name": null, "reasoning": "AI is said to make people dumber and to exist to replace them.", "valence": -0.9}
  ],
  "emotion": {"reasoning": "Profanity, capitals and insults express heated anger at AI and its supporters, as the writer says; the anxiety at the end is secondary.", "label": "anger", "targets": [{"target": "pro_ai_people", "other_name": null}, {"target": "ai_technology", "other_name": null}]},
  "arousal": {"reasoning": "Capitals, swearing and 'I'M SO DONE' signal very high activation.", "value": 95},
  "flags": {"seeks_information": false, "anti_ai_insult": false}
}

Example 3
Input: {"kind": "comment", "title": null,
"text": "In hindsight, the \"learn to code\" parroting was clearly a top signal. The CS career path started to show cracks and oversaturation long before LLMs started to go mainstream. Even without the rapid advancement and commercialization of AI, there would still be not enough job prospects for the sheer number of CS graduates. Worker outsourcing was a problem before everyone and their mothers knew what ChatGPT was.\nNow that everyone has learned their lesson, I find it quite interesting that everyone is trying to find the next career gold mine before it explodes. A CS career WAS a low-barrier-to-entry ticket to a comfy upper-middle class lifestyle maybe 10 years ago, I'm not sure if we'll see that again in our lifetime now that AI can automate most corporate tasks. Breaking into senior roles within the biggest industries is gonna become increasingly difficult without the junior positions to create those career pipelines."}
Output:
{
  "ai_relevant": {"reasoning": "The comment discusses AI's effect on software careers.", "value": true},
  "topics": {"reasoning": "Commentary on how AI and oversupply are closing off software careers, not the practical search for a job.", "labels": ["labor_automation"], "proposed_new_topic": null},
  "targets": [
    {"target": "ai_technology", "other_name": null, "reasoning": "AI is evaluated through its effects: it automates the work that junior roles and career pipelines depended on. The tone is analytical, so the valence is mildly negative.", "valence": -0.3}
  ],
  "emotion": {"reasoning": "Analytical commentary; the mild interest and resignation are too weak to code as an emotion.", "label": "none", "targets": []},
  "arousal": {"reasoning": "Calm, explanatory tone.", "value": 15},
  "flags": {"seeks_information": false, "anti_ai_insult": false}
}

Example 4
Input: {"kind": "comment", "title": null,
"text": "I recently had an MRI for a shoulder injury and it called out and annotated nearly all of what came days later in the radiologists report.\nAlso as a software engineer I can create far more than I could before and now spend more time thinking about what users need than random libraries I hope will let me get there faster. I also spend a lot of time reviewing and deslopping code but that doesn't undermine the days I used to spend just figuring out how to build hard things that now get 1-shot\nAnd economic productivity data is starting to show the gains too. It's early, but the tech is impactful when people learn how to use it (which takes time)\nIt's easy to see only the downsides when they're more visible on social media than the upsides which are all around us but look broadly similar to before"}
Output:
{
  "ai_relevant": {"reasoning": "The comment argues about AI's usefulness.", "value": true},
  "topics": {"reasoning": "The medical and software examples are evidence for a claim about what AI can do; the comment evaluates AI's capabilities rather than describing how the writer uses it.", "labels": ["ai_capabilities"], "proposed_new_topic": null},
  "targets": [
    {"target": "ai_technology", "other_name": null, "reasoning": "AI is described as accurate, productive and impactful, with minor caveats.", "valence": 0.7}
  ],
  "emotion": {"reasoning": "Measured confidence that AI's gains are real and growing.", "label": "optimism", "targets": [{"target": "ai_technology", "other_name": null}]},
  "arousal": {"reasoning": "Calm, reasoned argument.", "value": 20},
  "flags": {"seeks_information": false, "anti_ai_insult": false}
}

Example 5
Input: {"kind": "comment", "title": null,
"text": "Michael Feinberg: \"I worked as a counterintelligence specialist at the FBI for 15 years. The safety of the United States and its allies depends on our military's technological edge, our government's secret plans, and our ability to identify and frustrate the ambitions of foreign spies. China's infiltration of the AI industry and its access to advanced chips made by Huang's company, Nvidia, could end up costing Americans and others their lives.\n\"That Huang and other titans of industry seem indifferent to these concerns is disturbing. For President Trump to dismiss the potential harms is indefensible ...\n\"When I was at the FBI, I was sometimes asked what a mass-casualty counterintelligence failure would look like. One possibility was a military attack by a hostile power with access to America's most advanced technologies. Especially in light of Trump's negligence and Jensen's carelessness, my answer no longer feels hypothetical. AI chips that once gave the United States a strategic military advantage now appear to be in the hands of our only near-peer rival.\"\nRead more: https://theatln.tc/NfjR2GCA"}

Output:
{
  "ai_relevant": {"reasoning": "The text is about AI chips and national security.", "value": true},
  "topics": {"reasoning": "A shared quotation arguing that AI chips reaching China threaten US security; Trump and Nvidia appear as part of that argument.", "labels": ["military_security"], "proposed_new_topic": null},
  "targets": [
    {"target": "ai_companies", "other_name": null, "reasoning": "Shared without comment, so the poster is taken to share the quote's views: Nvidia's leader is called indifferent and careless.", "valence": -0.7},
    {"target": "government", "other_name": null, "reasoning": "President Trump's dismissal of the harms is called indefensible and negligent.", "valence": -0.8},
    {"target": "foreign_countries", "other_name": null, "reasoning": "China is presented as a hostile power infiltrating the AI industry.", "valence": -0.6}
  ],
  "emotion": {"reasoning": "Moral condemnation of leaders seen as acting wrongly ('indefensible', 'negligence') is anger, even in measured language; China is presented as a threat, not the object of the condemnation.", "label": "anger", "targets": [{"target": "ai_companies", "other_name": null}, {"target": "government", "other_name": null}]},
  "arousal": {"reasoning": "Measured register, but alarming content (mass casualties, lives at risk).", "value": 40},
  "flags": {"seeks_information": false, "anti_ai_insult": false}
}

Example 6
Input: {"kind": "post", "title": "Claude code not installing",
"text": "i tried to install claude code but it doesnt work, after pressing enter nothing happens, i waited for hours\n\nany help please"}
Output:
{
  "ai_relevant": {"reasoning": "The post is about installing an AI coding tool.", "value": true},
  "topics": {"reasoning": "A practical request for help setting up an AI coding assistant.", "labels": ["coding_with_ai"], "proposed_new_topic": null},
  "targets": [],
  "emotion": {"reasoning": "The writer reports a problem and asks for help without expressing an emotion.", "label": "none", "targets": []},
  "arousal": {"reasoning": "Flat, practical request.", "value": 10},
  "flags": {"seeks_information": true, "anti_ai_insult": false}
}

OUTPUT
Return a single JSON object that matches the schema provided. Within each field, give the reasoning
before the label or score.
