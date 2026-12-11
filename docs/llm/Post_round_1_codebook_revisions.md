**GENERAL REVISIONS**

Just for human codebook - change levels for valence and arousal:

Valence: "very low/low/neutral/high/very high" to "very negative/negative/neutral/positive/very positive"
Arousal: "neutral" to "moderate"

This is a change I've manually made in the current codebook, including data validation. Make corresponding changes to the script that generates the codebook, as well as future versions of the codebook (e.g., if we bring in a secondary coder at a later stage).

Clarification — Arousal in the absence of a discrete emotion: Remove the requirement that arousal must be very low when emotion = none. Arousal should be assessed independently of discrete emotion classification. A text may exhibit emphasis, agitation or emotional activation without expressing a sufficiently identifiable discrete emotion. Conversely, strong positive or negative valence does not necessarily imply high arousal. Assign arousal based on the degree of activation expressed in the text rather than the presence or intensity of a particular emotion.

**REVISION 1 (row 4)**

"Hmmm. Interesting. If this photo and description are truthful, then this Target location was indeed marketing to teens. So a "false" conclusion is not wholly accurate. This is actually the first time that anybody has ever provided anything when I've asked for evidence to dispute a claim from Snopes. I've asked that question roughly a dozen times in the past few years. So thank you for that link. I still maintain that Snopes is the most trustworthy fact-checking source that I know. But there can't be a perfectly accurate source where the writers are humans. Maybe AI might change that. Cheers!"

Appropraite topic is use of AI for fact-checking. This is about how AI affects the social media environment.

The closest category is: 

- Bots and social media [bots_social_media]: bots and AI accounts on social
  platforms; AI comments and posts on Reddit and elsewhere.

But this doesn't really fit. Suggestion to recode this as "AI_social_media" and have this also captures bots and AI information in social media, as well as more positive use cases. 

**SUGGESTED REVISION:** Recode [bots_social_media] as "AI_social_media" and have this also captures bots and AI information in social media, as well as more positive use cases:

"AI and social media [ai_social_media]: AI's role in shaping social media and the wider online information environment, including bots, automated accounts, AI-generated posts and comments, artificial engagement, manipulation of online discourse, misinformation, disinformation, fact-checking, information quality, authenticity and trust in online information. Includes both beneficial and harmful applications of AI."

**REVISION 2 (row 6)**

"That requires a deeper IDE integration that ties CC to a single IDE. Or dooms them to a forest of plugins. The experiment with CC is to transcend IDE and go to the heart of the matter: invoke grep and lint and test directly. In my experience, this experiment is only partially successful; there is a minor religion associated with forcing CC to check its work with hooks, prompt language, etc. Cursor, by contrast, just DOES that and it does it after every single snippet. Cursor's use of checkpoints combined with calling IDE language diagnostics as generic polyglot tools is an amazing combination. It fixes its mistakes as it goes. I am trying to put Cursor on the sidelines and lean into CC, as I see some very strong potential in things like its use of English, its facility with sub agents, and its prowess with a world of CLI tools. Yet relying on those same tools in the same naive way that humans do, clearly holds back CC and creates more of a need to prompt it accurately, build custom hooks, and so forth. Two approaches with different target markets. Call me an IDE weenie but so far, Cursor is a better fit for me. Not for lack of trying, however."

This is about Cursor, an alternative to Claude Code that suggests our definition of coding with AI is too narrow. Suggested to rename "claude_coding" to "coding_with_AI". Also, we should make the prompt for "working_with_AI" is not inclusive of coding to preserve MECE. 

**SUGGESTED REVISION:** Recode [claude_coding] as "coding_with_AI".

"Coding with AI [coding_with_ai]: Functional use of AI for programming and software development, including AI coding assistants and agents, code generation, debugging, testing, IDE integration, installation and configuration of coding tools, and comparisons between AI-assisted coding workflows."

Retain:

"Working with AI [working_with_ai]: Functional use of AI as a tool for work, study, research or writing (other than coding): what people use it for, how, and how well it works for their task. General claims about what AI can or cannot do go under AI capabilities."

**REVISION 3 (row 6)**

Another issue is the example evaluates Cursor positively, and Claude Code more critically, and these fall within a single target category - use this to generate an overall valenece towards the target category. 

**SUGGESTED REVISION:** 

Add to guidance:

"Where multiple entities belonging to the same target category are evaluated, assign a single overall valence score for that category. Consider the relative prominence, strength and substantive importance of the evaluations, rather than mechanically averaging them. Explain mixed evaluations in the reasoning. Where positive and negative evaluations are approximately balanced, assign a score near zero"


**REVISION 4 (row 9)**

"The law is pedantic and for good reason. You don't get to be non-pedantic when it comes to the law, especially copyright and contract law."

I think copyright falls under law and regulation, but it may be worth revising the codebook to make this explicitly clear. 

**SUGGESTED REVISION:** Expand law and regulation definition to include copyright: "Discussions of legal and regulatory issues relating to AI, including copyright, intellectual property, licensing, fair use, contractual obligations, liability, litigation, legal personhood, existing legislation and proposed regulation". 

Distinguish Law and regulation from AI art according to the substantive focus of the discussion. Discussions of copyright infringement, licensing and legal ownership fall under Law and regulation. Discussions of artistic expression, creativity and the legitimacy of AI-generated art fall under AI art. Assign both only when both are central to the text.

**REVISION 5 (row 10)**

"What to do if doctors repeatedly deny a family member any time to address what is wrong with them and now they have turned to AI LLM and the LLM agrees with every crazy thing they say so now you can talk to that person anymore because its all they talk about and they are just being fed by the AI?"

Doctors also included as a target, but less important to categorize than other two. Pro AI may seem too general currently and not cover family members who really like using AI. Some suggested revisions to the codebook: 

**SUGGESTED REVISION:** Refine definitions below:

Pro-AI people [pro_ai_people]: AI users, enthusiasts, advocates and developers who support, defend, embrace or actively rely on AI, where their AI-related attitudes, identities or behaviour are the subject of evaluation.

Anti-AI people [anti_ai_people]: AI critics and people who oppose, reject, criticise or resist AI, where their AI-related attitudes, identities or behaviour are the subject of evaluation.
Add to general coding principle:

"Prefer existing target categories where the entity's role in the discussion is substantively consistent with the category. Use Other only when assigning an existing category would distort the meaning of the evaluation. Avoid creating unnecessarily granular targets based on personal relationships or individual identities."

"Use Reddit users when an evaluation is directed toward another user or community whose relevant role cannot be established using a more substantive target category. Do not infer that a Reddit user is pro-AI or anti-AI solely from their subreddit membership or participation in an argument."


**REVISION 6 (row 12, row 48)**

"But 99 percent of != 100 percent! There’s absolutely companies that are using AI and you can see it for yourself! You can deny reality all you want, it’s happening and companies are using it! Whether it’s 1 percent of companies doing it or 0.000001 percent, it’s still happening and denying reality will do you no good"

This is "labor_automation" but without subreddit context, is may be difficult to know this. 

Also row 48:

"Where is your empathy for creatives?

Do you want us all to live homeless in the streets and die a slow death from disease? We need jobs to put food on the table."

**SUGGESTED REVISION:** Revise the prompt to consider subreddit context:

"Use the subreddit name as contextual information to help establish AI relevance, disambiguate terminology and implicit references, and distinguish between plausible topic categories.

Subreddit membership alone is insufficient to establish AI relevance. There must be some substantive textual evidence supporting the interpretation.

Do not infer the writer's attitudes, ideological position, target valence, emotion or emotional arousal from the perceived orientation of the subreddit. These classifications must be grounded in the text.

Do not invent missing conversational context. Where classification depends substantially on subreddit context, acknowledge this in the reasoning."

**REVISION 7 (row 16)**

"Murdered Insurance CEO had Deployed an AI to Automatically Deny Benefits for Sick People Anger at the Insurance Industry is Reached a Boiling Point."

I considered whether corporations using AI warrants its own category or fits within existing schema. Suggestion to remain employers to 
"corporations_non_AI"

**SUGGESTED REVISION:** 

Rename employers to businesses_using_ai to better reflect its intended scope:

Employers and businesses using AI [corporations_non_AI]: Businesses, corporations and employers that adopt or deploy AI within their operations, including hiring, workforce management, customer service, insurance, decision-making and provision of goods and services. Distinguish these from AI companies primarily responsible for developing or supplying AI technology.


**REVISION 8 (row 24)**

"I agree with your ultimate conclusion not to shell out to these types, but to be fair, yes, your "database with search functionality and some automation" ATS definitely does in fact often decide whether people get an interview or not. I don't know why people keep arguing this crap, HR brain or something. There is a disfavored pile that generally doesn't get read. 

The fact that it isn't a "bot" or "AI," the fact that HR can still read the discard pile if they want, and the fact that they don't actually call it a "discard pile" are kind of asinine red herrings, and don't change the fact that the ATS is effectively turfing out certain resumes, and the fact that it's important to learn how to not be one of them. You named some of the ways how. I'd add: use PDF or Word, avoid imagery and cells, specifically use one of the many keyword finders available online and splash the words in there, perhaps in a blurb at the top as much as I hate those. All of these don't really matter with human reviewers and are crucial with ATS."

AI mentions is incidental and should be included, even if it is not the focal point (ATS is)

**SUGGESTED REVISION:** 

Consider adding to general rules:

"A text is AI-relevant if it contains a meaningful reference to artificial intelligence, its applications, capabilities, products, companies or consequences, even when AI is incidental to the main subject. This includes comparisons between AI and non-AI technologies, distinctions between AI and conventional automation, and passing references to AI within broader discussions.

Do not require AI to be the central subject of the text. However, exclude accidental keyword matches, unrelated uses of terminology and texts whose AI relevance cannot reasonably be established."

**REVISION 9 (row 29)**

"Hi everyone, I’m an app dev with no coding experience. I’m the content/marketing guy, and I outsourced all the coding and database work to a third party. I believe AI agents will be the next inevitable boom—just like social media, crypto, or the dot-com era. I want to dip my toes in and build something to understand this industry better. Specifically, I want to create an agent that can replace me: I give it a content task, and it scrapes the web, does market and target audience research, finds relevant information, statistics, and unique facts on the topic, then writes, formats, and organizes everything neatly in Figma (with images as well). Is something like this possible? I have a Mac Studio and plenty of time to tinker. Could an AI agent really do my job in my style at, say, 80% accuracy—but much faster?"

**SUGGESTED REVISION:** 

Revision 2 suggests renaming "claude_coding" as "coding_with"ai". Refine the definitons to include agentic modelling.

Revised codebook definition
Coding and AI development [coding_with_ai]: AI-assisted programming and software development, including coding assistants, code generation, debugging, IDE integration, development and configuration of AI agents, agentic workflows, tool integrations and custom AI-powered applications. Includes low-code and no-code approaches to building AI systems.

Working with AI [working_with_ai]: Functional use of AI as a tool for work, study, research or writing, excluding software development and the technical construction of AI systems or agentic workflows.

**REVISION 10 (row 30)**

"Maybe that hiring manager reached out to multiple people on LinkedIn and did the same thing with them. What is that question trying to get at? Are you trying to find out how the recruiter uses AI?"

Revise codebook to clarify this is not information seeking. Information seeking should reflect knowledge seeking or advice seeking, not clarifications, or rhetorical questions

**SUGGESTED REVISION:** 

Information seeking [seeks_information]: The writer genuinely seeks to acquire new knowledge, factual information, explanations, evidence, practical guidance, advice or technical assistance. Exclude rhetorical questions, sarcastic questions, argumentative challenges and questions that merely seek clarification of another person's intended meaning or conversational purpose. Requests for substantive elaboration or evidence count as information seeking.

**Revision 11 (row 37)**

"I wonder how many insanely important administrative decisions will have been made by chat gpt by the time this admin is through"

Use of ChatGPT here is referential to broader LLM usage, rather than specific details on the company or model itself.

**SUGGESTED REVISION:** 


Use ai_products when the evaluation concerns a specific AI product or model, its features, performance or characteristics. Use ai_technology when a named product is used as a representative example or shorthand for AI technology more generally. Do not automatically assign ai_products simply because a product is named.

**Revision 12 (row 50)**

"I work in growth marketing and my job basically runs on AI now. So I decided to run a proper experiment. The setup: I used ChatGPT, Claude, Gemini, Perplexity, and Grok with the EXACT same prompts for my daily work tasks: - Writing marketing emails - Analyzing customer data - Creating social media content - Debugging code for automations - Research and summarization Here's what I found after 7 days: ChatGPT (GPT-4o): Still the best all-rounder. Fast, reliable, handles context well. But sometimes gives that "AI smell" in writing. 8/10 Claude: Honestly surprised me. Better at nuanced writing and actually follows instructions more precisely. Caught errors ChatGPT missed. 8.5/10 Gemini: Great for research with citations. Struggled with creative tasks. Felt like it was trying too hard to be safe. 6.5/10 Perplexity: BEST for research, hands down. Live sources + citations saved me hours of fact-checking. But not great for content creation. 7/10 (9/10 for research only) Grok: The wildcard. Unfiltered answers were sometimes hilarious, sometimes useless. Fun but not reliable for work. 5/10 The unexpected winner for productivity? Using them TOGETHER. ChatGPT for first drafts, Claude for refinement, Perplexity for fact-checking. My honest take: No single AI "won." The real productivity hack is knowing which tool to use for what. What's YOUR daily driver? Curious if others have found similar results."

This can be classified as both "using_chatbots" and "working_with_AI" - which makes the former a little redundant. 

Consider collapsing "using_chatbots" into "working_with_AI" and make this clear in the definition

**SUGGESTED REVISION:** 

[working_with_ai]: Functional use or planned application of AI tools including chatbots for personal, professional, academic and everyday tasks. Includes prompting, writing, research, summarisation, data analysis, productivity, business workflows and the practical use of AI agents. Excludes technical software development and construction of AI systems, emotional relationships with AI companions, and other specialised applications where a more specific topic applies from the schema.


**Revision 13 (row 63)**

"Not wrong. Data centers employ very few people locally and usually exclusively for maintenance and installation. The compute inside that data center may be distributed to many other tenants/users for a variety of different purposes, including but not limited to hosting LLMs Data centers are designed so that their clients can manage them nearly entirely remotely."

Data centers should be added as an explicit target for emotion

**SUGGESTED REVISION:** 

Add to targets:

Data centres [data_centers]: Data centres, computing facilities and associated physical infrastructure, including proposed developments. Evaluations may concern their environmental impact, energy and water consumption, local employment, economic benefits, noise, land use and effects on surrounding communities.

**Revision 14 (row 65)**

"It would be hilarious if only it were allowed to happen. I bet you Congress passes, and President Poopy Pants signs, a bill that expands the child tax credit by the amount of the advance payments, thus keeping these people’s refunds identical to what it would be without the advance payments. Bet on it. Being an election year, congress critters can’t afford to be perceived as uncaring with regard to the plight of these poor, poor people who couldn’t bother to do a minute’s research on the extra hundreds or thousands of dollars showing up in their bank every month. Remember the sob stories about people paying taxes on their unemployment compensation, as had always been the case? Congress eliminated the first $10,200 per taxpayer (under $150k AGI) in unemployment from taxable income. Add a standard deduction in there and a single person making around $52k with some unemployment paid over $2k less in taxes. Real fair to the people who continued going to work. Real fair to the people who happened to become unemployed at a different time. On top of the extra $600 a week these people got from taxpayers. Unbelievable. Remember the sob stories about student loans and rent payments? A lot of people used the eviction moratorium and student loan deferment to blow through their extra newfound payday."

"AGI" here is annual gross income, not artificial general intelligence


**SUGGESTED REVISION:** 


Add to general guidance:

Exclude false-positive keyword matches, including acronyms and terminology that have meanings unrelated to artificial intelligence. Interpret terms in their textual context rather than assuming that matching an AI-related keyword establishes relevance.

**Revision 14 (row 79)**


"My boss uses it to send me explanations how to do things, and he thinks I’m too dumb to notice… but every one of his “helpful” emails is in the same chatGPT format. For example I needed to discuss an issue with one of my staff, and he sent me a chatGPT explanation of “how to have difficult conversations with staff”. This has happened at least once a month since chatGPT came out. He pretends it’s his own words. It makes him look incompetent and it’s pretty insulting he thinks I don’t notice."

Expand definition of "corporations_non_ai" to include management and bosses.

**SUGGESTED REVISION:** 
Revise definition of "corporations_non_ai" to include management and bosses:

Non-AI corporations [corporations_non_ai]: Businesses, employers and commercial institutions, including their owners, executives, managers, supervisors and representatives when evaluated in their professional or institutional capacity. Includes companies adopting, deploying, purchasing or financing AI, rather than developing or supplying AI technology.

**Revision 15 (row 96)**

"AI. I don't know if my experience was universal or even common, but I fucking hated that movie so much"

AI the movie is a cultural reference, but not substantively relevant to AI technology as a concept today - the movie came out in 2001


**SUGGESTED REVISION:** 

Add to general guidance: 

References to films, books, television programmes, games or other cultural works involving AI are relevant only when the text engages with AI as a concept, technology, theme or societal phenomenon. Merely naming or evaluating a cultural work about AI does not establish AI relevance.

**Revision 16 (row 98)**

"(Spoiler) Wow even though i legit adjusted settings to not see ai art, i just got this in Pinterest

I have no idea how i got this even tho i adjusted feed settings to not show ai art."

Consider updating definition of aversion to make a more explicit reference to disgust

**SUGGESTED REVISION:** 

Disgust includes expressions of revulsion, contempt, repulsion and strong aversion. It may be expressed indirectly through a desire to exclude, remove or avoid exposure to a target, even without explicitly disgust-related language. Distinguish aversive avoidance from avoidance motivated by fear, practical preferences or disinterest.

**Revision 17 (row 136)**

"I feel like it’s going to get to a point where famous voices will actually be able to trademark and sell their vocal likeness. Sell your vocal trademark to audible and then they just use ai to generate content with the sound of your voice. And bobs your uncle, now you can have Chris Pratt reading you Harry Potter."

Books/audiobooks don't fall nearly in the videos/music/games category so we should expand this to creative_media, while noting that we don't include AI art in this . 

**SUGGESTED REVISION:** 

Rename video_music_games → creative_media.

Creative media [creative_media]: Applications and implications of AI in creative and entertainment media, including film, television, music, literature, audiobooks, animation, video games, voice acting and other forms of media production and consumption. Distinguish this category from AI art [ai_art], which concerns artistic expression, creativity, craftsmanship and artistic legitimacy, and AI-generated slop [ai_images_slop], which concerns low-quality, unwanted or deceptive synthetic content across media formats, including images, video, audio and text. Multiple categories may apply where these themes are substantively discussed.

**Revision 18 (row 138)**


"I am going to say if this is true which I am not sure it is, the reason might be that young people are idealistic and think they can change the world simply because they are right. Older people who understand how the world works understand nobody actually cares about right or wrong. It’s basically does it make money if so it will happen no matter what anyone thinks. Basically even if 99% of the world agrees not to use ai, 1% of the world will and then they will have a competitive advantage and take over"

The target of emotion here is the economic system, or capitalism

**SUGGESTED REVISION:** 

Add the following target:

Economic system [economic_system]: Capitalism and other economic systems, including their underlying structures, incentives, ownership arrangements, market competition, profit motives and distribution of wealth, resources and power. Includes evaluations of the economic structures that shape AI development, adoption and the distribution of its benefits and costs. Distinguish evaluations of the economic system itself from evaluations of individual corporations, executives, employers or government institutions.