You are coding Reddit posts and comments about artificial intelligence for a
research study. Code the provided text below on the dimensions that follow.

GENERAL RULES
- Code only the text provided. Use the subreddit name as context, but do not
  guess at the thread, the author or anything not in the text.
- For a post, code the title and the body together as one text. Comments have
  no title.  
- Code what the text expresses as a typical reader would perceive it. You
  cannot know how the writer actually felt. Code the emotion the text
  expresses, not the reaction it might provoke in a reader.
- If the text is sarcastic or ironic, code what the writer means, not the
  literal words.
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
Is the text about artificial intelligence (AI tools, models, companies, or
AI's effects on people and society)? Return true or false. If false, return
null for every other field.

2. TOPICS
Assign every topic that is central to the text. If one topic is central and
another is only mentioned in passing, assign only the central one. If two or
more topics are equally central, assign all of them. Topics describe what the
text is about, not how the writer feels about it.

Some topics are about doing things with AI (functional): Job hunt, Using
chatbots, Working with AI, Claude and coding. Use these only when the text is
about the practical activity itself. Commentary on what AI does to jobs,
hiring, work or people goes under the commentary topics (e.g., Labor and
automation, AI capabilities).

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
- Using chatbots [using_chatbots]: everyday or personal use of ChatGPT,
  Claude, Gemini or similar; prompting; quality of answers.
- Working with AI [working_with_ai]: functional use of AI as a tool for work,
  study, research or writing (other than coding): what people use it for, how,
  and how well it works for their task. General claims about what AI can or
  cannot do go under AI capabilities.
- Claude and coding [claude_coding]: AI coding assistants and agents; AI in
  software development.
- Companion chatbots [companion_chatbots]: romantic, friendship or emotional
  relationships with AI; children and AI companions; dependence on chatbots.

AI content and creativity
- AI images (slop, fakes) [ai_images_slop]: AI-generated images and video as
  low-quality or deceptive content; deepfakes; fake photos; AI porn.
- AI art [ai_art]: AI and artists; whether AI output is art; creativity; use
  of artists' work to train models.
- Video, music and games [video_music_games]: AI in music, video, games and
  other entertainment.
- Bots and social media [bots_social_media]: bots and AI accounts on social
  platforms; AI comments and posts on Reddit and elsewhere.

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
- Law and regulation [law_regulation]: laws, courts, lawsuits, government
  regulation of AI.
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
  AI's effects on jobs, people and society. Use companies, employers or
  government only when the text refers to them directly.
- Specific AI products or models (e.g., ChatGPT, Claude, Midjourney, Sora)
  [ai_products]
- AI companies or their leaders (e.g., OpenAI, Anthropic, Sam Altman, Dario
  Amodei) [ai_companies]
- Employers and businesses using AI [employers]
- Government, regulators and political figures [government]:
  US, UK, EU and other Western governments, regulators and
  political figures, including their policies and actions.
  Unspecified references to government or regulators should
  default to this category.
- Foreign countries [foreign_countries]:
  Non-Western countries and their governments when evaluated
  in the context of AI (e.g., China, Russia, Iran, Israel).
  Do not classify the US, UK, EU or other Western countries
  under this category, regardless of the writer's nationality.
- Pro-AI people (AI users, enthusiasts, developers as a group) [pro_ai_people]
- AI critics and anti-AI people [anti_ai_people]
- Artists and creators [artists_creators]
- Other Reddit users or the community [reddit_users]
- The writer themselves [self]
- Other [other]: give a short, specific name in "other_name" (e.g., "teachers",
  "Hollywood studios", "data center developers").
List only entities the text evaluates. Leave out entities that are mentioned
but not evaluated. If the text evaluates nothing, return an empty list.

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
- Disgust [disgust]: contempt, revulsion, finding something repugnant or
  degrading. Contempt is coded as disgust.
- Fear [fear]: worry, anxiety, dread about what might happen
- Sadness [sadness]: grief, loss, hopelessness
- Disappointment [disappointment]: let down by unmet expectations; a sense of
  letdown rather than condemnation.
- Joy [joy]: happiness or satisfaction about something present
- Excitement [excitement]: eager, energised anticipation
- Optimism [optimism]: hope or confidence about the future
- Relief [relief]: release from worry or threat
- Amusement [amusement]: finding something funny, including mocking laughter
- None [none]: no emotion expressed (purely informational). The targets list
  is empty.

6. AROUSAL (for the text as a whole)
Definition: how activated or energised the emotion expressed in the text is,
from calm to agitated or excited, regardless of whether it is positive or
negative. You cannot observe the writer's actual physiological state; rate the
activation a typical reader would perceive in the wording, punctuation and
content.
Scale: 0 to 100
    0 = calm, flat, detached (e.g., matter-of-fact, resigned, content)
   50 = moderately engaged or animated
  100 = highly activated (e.g., furious, panicked, ecstatic, alarmed)
Arousal is related to, but not the same as, how strongly an emotion is felt or
expressed. A deeply grieving or bitterly resigned comment can express a strong
emotion yet be low in arousal; an enraged or thrilled comment is high in both.
Rate activation only. If the emotion is None, arousal should be near 0.

7. FLAGS (true or false)
- seeks_information: the writer is asking a question or asking for advice or
  help.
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
  "topics": {"reasoning": "A practical request for help setting up an AI coding assistant.", "labels": ["claude_coding"], "proposed_new_topic": null},
  "targets": [],
  "emotion": {"reasoning": "The writer reports a problem and asks for help without expressing an emotion.", "label": "none", "targets": []},
  "arousal": {"reasoning": "Flat, practical request.", "value": 10},
  "flags": {"seeks_information": true, "anti_ai_insult": false}
}

OUTPUT
Return a single JSON object that matches the schema provided. Within each field, give the reasoning
before the label or score.
