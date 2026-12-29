"""Every script the benchmark voices read. All of it was written for this project.

SEEN was used while the live settings were chosen, so it only counts as tuning evidence.
HELD_OUT, LANGUAGES and the ECHO held-out lines were written after the settings were fixed in 84d1cbf.
Do not tune on them. If a setting is ever chosen by looking at them, move them to the tuning side
and write new ones. Braces hold accepted spellings, first one spoken. See score.py.
"""

SEEN = (
    "When we started planning this release, most of the team expected the storage work to take about two weeks, "
    "but the first review showed that nearly every screen depended on the old format in some way. "
    "So instead of rewriting everything at once, we decided to move one part at a time and keep both versions running "
    "until the numbers matched. That sounds slower, and in a way it was, yet it meant nobody lost a single note "
    "while the change was happening. The part that surprised me was how much time we spent explaining the plan. "
    "Engineers wanted to know which tests would fail, designers asked whether the layout would move, and support "
    "wanted a short answer they could paste into an email. If I had to do it again, I would write that answer first, "
    "because it forces you to decide what actually matters to the people who use the product every day. "
    "The other lesson is about measuring things before arguing about them. We had a long debate over whether search "
    "was slow, and it turned out the search itself was fine, but the window was drawing the same list three times. "
    "One afternoon with a profiler ended a discussion that had been going on for most of the month. "
    "So my advice is simple. Pick the smallest change that proves the idea, show the result to somebody who does not "
    "work on your team, and only then decide how big the project really needs to be."
)

HELD_OUT = [
    # Read by two voices each, once at a natural pace and once with the pauses cut short.
    "The kitchen on the third floor closes early on Wednesdays, so if anybody wants coffee during the afternoon workshop "
    "they should bring it with them. We expect around thirty visitors, and most of them have never been in this building. "
    "Somebody needs to stand near the elevator and point people towards the garden entrance, because the main door will be "
    "locked for repairs. After lunch we split into smaller groups. Each group gets a printed map, a box of coloured pens and "
    "one difficult question about the neighbourhood. I would rather hear five honest answers than twenty polite ones. "
    "Please remind the photographer that several guests asked not to appear in any pictures. When the groups come back, "
    "we will pin the maps along the corridor and walk past them slowly, without explaining anything at first. "
    "It usually takes a few minutes before someone notices the pattern, and that is the moment worth waiting for.",

    "Our supplier in the north called yesterday to say that the wooden crates arrived wet again. Nobody is certain whether "
    "the rain came through the truck or through the warehouse roof, but the oranges at the bottom were already soft. "
    "I asked for photographs and a written statement, since last winter we paid for damage that was never ours. "
    "Meanwhile the shops still need fruit before the weekend, so my suggestion is to buy a small amount locally and accept "
    "the higher price. Let me be clear that this is not a permanent arrangement. If the same thing happens a third time, "
    "we should look for another carrier, even though the current one has been friendly and quick to answer the phone. "
    "Friendly is pleasant, but dry oranges are better. Could somebody also check the insurance document tonight? "
    "I remember a sentence about water, and I would like to read it before anyone makes a promise.",

    "Learning to repair old bicycles taught me more about patience than any book did. The first one I bought had been standing "
    "in a barn for eleven years, and every bolt was rusted into place. I broke two of them on the first evening and nearly "
    "gave up. A neighbour showed me how to warm the metal gently, wait, and then turn it only a little at a time. "
    "What looked like doing nothing was actually the important part of the work. By spring the wheels were spinning quietly, "
    "although the brakes still complained in wet weather. Since then I have finished nine more, and I gave most of them away. "
    "People often ask which tool matters most. They expect an expensive answer, but it is a cheap notebook. "
    "I write down where each piece came from, how it was facing, and what I tried. Without those pages, "
    "I would be guessing every single time I came back to a job after a busy week.",

    "Before the school trip leaves on Monday, there are three things we still have to settle. First, the bus company wants a "
    "final headcount, and we have not heard back from seven families. Second, two of the children cannot eat nuts, so the "
    "packed lunches must be checked by hand rather than ordered from the usual bakery. Third, the museum has moved our tour "
    "forward by half an hour, which means everyone has to be at the gate earlier than the letter said. "
    "I will send a short message this evening and phone whoever has not replied by noon tomorrow. "
    "Please do not change the seating plan again without telling Miriam, because she matched the quieter children with a friend. "
    "If it snows, we will not cancel straight away. The driver decides at six in the morning, and we follow that decision. "
    "Last year we argued about it in the car park for an hour, and nobody enjoyed that.",
]

LANGUAGES = {
    "en": {
        "voices": ["Evan (Enhanced)", "Karen"],
        "technical": ["The API gateway returns a timeout when the database connection pool is full.",
                      "Please rebase the feature branch and rerun the integration tests.",
                      "We cache the authentication token in memory, not on disk.",
                      "Kubernetes restarted the container after the memory limit was reached.",
                      "The encryption key rotates every night, and the old certificate expires."],
        "names": ["Olivia and Marcus will present the results to Eleanor.", "Please ask Dmitri to call Sofia in Barcelona.",
                  "Hannah moved from Toronto to Melbourne last summer.", "Gabriel thinks that Nathan already spoke to Isabella."],
        "numbers": ["The invoice total is {4,850|four thousand eight hundred and fifty|four thousand eight hundred fifty} dollars.",
                    "Move the call to {3:45|three forty five} on the {17th|seventeenth} of October.",
                    "Only {12|twelve} of the {96|ninety six} servers were updated.",
                    "Growth was {7.5|seven point five} {percent|%} in {2024|twenty twenty four}."],
        "short": ["Yes.", "No, not yet.", "Okay.", "I agree.", "Say that again?", "Exactly.", "Maybe tomorrow.", "Thank you."],
    },
    "en-IN": {
        "voices": ["Rishi", "Tara", "Aman"],
        "technical": ["The payment gateway failed because the webhook signature did not match.",
                      "Kindly restart the staging server and check the error logs once.",
                      "We should add an index on the customer table before the next deployment.",
                      "The mobile app crashes when the network switches from wifi to cellular.",
                      "Our cloud bill increased because nobody deleted the old snapshots."],
        "names": ["Ananya and Rohit will meet the client in Hyderabad.", "Please share the document with Kavitha and Arjun.",
                  "Sandeep is travelling from Pune to Chennai tonight.", "Meera said that Vikram has approved the leave request."],
        "numbers": ["The budget is {25|twenty five} lakh rupees for this quarter.",
                    "We have {340|three hundred and forty|three hundred forty} open tickets and only {6|six} engineers.",
                    "The train leaves at {9:20|nine twenty} from platform number {4|four}.",
                    "Sales went up by {18|eighteen} {percent|%} after Diwali."],
        "short": ["Yes, correct.", "No.", "One minute.", "I will check.", "Sure, please go ahead.", "Not possible today.", "Okay, done.", "Thank you."],
    },
    "hi": {
        "voices": ["Lekha"],
        "technical": ["{सर्वर|server} बंद होने की वजह से {डेटा|data} सुरक्षित नहीं हो पाया।",
                      "नया संस्करण लगाने से पहले पुरानी फ़ाइलों की नकल बना लो।",
                      "{कंप्यूटर|computer} की याददाश्त भर गई है इसलिए काम धीमा चल रहा है।",
                      "इस समस्या को ठीक करने के लिए हमें पूरा कोड दोबारा देखना होगा।"],
        "names": ["अंजलि और राहुल कल दिल्ली से वापस आएँगे।", "कृपया यह जानकारी सुरेश और प्रिया को भेज दीजिए।",
                  "मोहन ने कहा कि कविता लखनऊ में रहती है।"],
        "numbers": ["हमें इस काम के लिए {पच्चीस|25|२५} लोग चाहिए।", "बैठक सुबह {ग्यारह|11|११} बजे शुरू होगी।",
                    "कुल खर्च {तीन|3|३} लाख रुपये से ज़्यादा नहीं होना चाहिए।", "{बारह|12|१२} में से केवल {सात|7|७} लोगों ने जवाब दिया।"],
        "short": ["हाँ।", "नहीं।", "ठीक है।", "बिल्कुल सही।", "अभी नहीं।", "एक मिनट रुकिए।", "मुझे नहीं पता।", "धन्यवाद।"],
    },
    "hinglish": {
        "voices": ["Lekha"],
        "technical": ["कल की {deployment|डिप्लॉयमेंट} {fail|फेल} हो गई क्योंकि {database|डेटाबेस} {full|फुल} था।",
                      "पहले {code|कोड} {review|रिव्यू} कर लो, फिर {branch|ब्रांच} {merge|मर्ज} करना।",
                      "{Server|सर्वर} {restart|रीस्टार्ट} करने के बाद {login|लॉगिन} का {issue|इश्यू} ठीक हो गया।",
                      "इस {feature|फीचर} का {design|डिज़ाइन} अभी {final|फाइनल} नहीं हुआ है।"],
        "names": ["नेहा ने {client|क्लाइंट} को {email|ईमेल} भेज दिया है।", "अमित और पूजा {Bangalore|बैंगलोर|बेंगलुरु} {office|ऑफिस} से {join|जॉइन} करेंगे।",
                  "{Manager|मैनेजर} ने कहा कि विकास को {training|ट्रेनिंग} चाहिए।"],
        "numbers": ["{Meeting|मीटिंग} शाम को {पाँच|5|५} बजे {start|स्टार्ट} होगी।", "इस {project|प्रोजेक्ट} का {budget|बजट} {दस|10|१०} लाख रुपये है।",
                    "{Team|टीम} में अभी {आठ|8|८} {developers|डेवलपर्स} हैं और {दो|2|२} {testers|टेस्टर्स}।"],
        "short": ["हाँ, {okay|ओके}।", "{Sorry|सॉरी}, नहीं हो पाएगा।", "{Done|डन}।", "{Please|प्लीज़} थोड़ा {wait|वेट} करो।", "{Good|गुड} {idea|आइडिया}।", "{Thank you|थैंक यू}।"],
    },
}

# What the other side says, and what the person at the microphone says straight after it.
# None marks a line without an answer. The answers are built to look like the line before them.
ECHO = {
    "tuning": [
        ("We should move the launch to the first week of April.", "We should not move the launch to the first week of April."),
        ("The storage work needs about fifteen days to finish.", "The storage work needs about fifty days to finish."),
        ("Everybody liked the new onboarding screens in the last test.", None),
        ("I can send the updated contract to the client tonight.", "I can send the updated contract to the client tomorrow."),
        ("The search results are correct but they arrive too slowly.", None),
        ("Let us keep the old export format for one more release.", "Yes, okay."),
        ("Two of the servers were offline during the weekend.", None),
        ("We agreed to pay the invoice before the end of the month.", "We never agreed to pay the invoice before the end of the month."),
        ("The support team wants a short answer they can copy.", None),
        ("Please add a warning when the disk is nearly full.", "I already added that warning last week."),
        ("The next demo is on Tuesday at ten in the morning.", "The next demo is on Thursday at ten in the morning."),
        ("Most of the feedback was about the settings page.", None),
        ("We can remove the old button without telling anyone.", "We can't remove the old button without telling anyone."),
        ("The design review takes place in the large room.", None),
        ("Someone has to write the notes for the new version.", "Right."),
        ("The battery lasted almost nine hours in our test.", None),
    ],
    "held-out": [
        ("The museum wants the final drawings before Christmas.", None),
        ("We will need twelve volunteers for the evening shift.", "We will need twenty volunteers for the evening shift."),
        ("The river path is safe for children after sunset.", "The river path is not safe for children after sunset."),
        ("Nobody has checked the fire exits since the summer.", None),
        ("The ticket price should stay at eight dollars.", "The ticket price should stay at eighteen dollars."),
        ("Our neighbours complained about the music on Saturday.", None),
        ("I think the blue poster is easier to read from far away.", "I don't think the blue poster is easier to read from far away."),
        ("The caterer needs a list of allergies by noon.", "Okay, sure."),
        ("The rehearsal starts at six and ends around nine.", None),
        ("The insurance covers damage caused by the visitors.", "The insurance excludes damage caused by the visitors."),
        ("Please ask Harold to unlock the side gate early.", "Please ask Martin to unlock the side gate early."),
        ("The lights in the back hall are flickering again.", None),
        ("We always print the programme on recycled paper.", "We rarely print the programme on recycled paper."),
        ("A local band offered to play during the break.", None),
        ("The parking area opens one hour before the show.", "I agree."),
        ("All the chairs must be returned on Sunday evening.", None),
    ],
    "held-out hi": [
        ("हमें यह दुकान अगले महीने बंद करनी चाहिए।", "हमें यह दुकान अगले महीने बंद नहीं करनी चाहिए।"),
        ("बारिश की वजह से सारे रास्ते बंद हो गए थे।", None),
        ("इस कमरे में बीस लोग आराम से बैठ सकते हैं।", "इस कमरे में तीस लोग आराम से बैठ सकते हैं।"),
        ("माली कल सुबह नए पौधे लेकर आएगा।", None),
        ("किताबें सोमवार को वापस करनी होंगी।", "किताबें शुक्रवार को वापस करनी होंगी।"),
        ("रसोई का सामान ऊपर वाली अलमारी में रखा है।", None),
        ("मुझे यह रंग बहुत अच्छा लगता है।", "हाँ, ठीक है।"),
        ("बच्चों की छुट्टियाँ अगले हफ्ते शुरू हो रही हैं।", None),
        ("टिकट का दाम कम करना सही फैसला था।", "टिकट का दाम कम करना गलत फैसला था।"),
        ("शाम को सब लोग नदी के किनारे मिलेंगे।", None),
    ],
    "held-out hinglish": [
        ("हमें इस event का budget थोड़ा बढ़ाना चाहिए।", "हमें इस event का budget थोड़ा घटाना चाहिए।"),
        ("Photographer ने कहा कि सारी photos ready हैं।", None),
        ("कल का show शाम को सात बजे start होगा।", "कल का show शाम को आठ बजे start होगा।"),
        ("Hotel की booking अभी तक confirm नहीं हुई है।", None),
        ("मुझे लगता है कि यह plan काम करेगा।", "मुझे नहीं लगता है कि यह plan काम करेगा।"),
        ("Guest list में दो नाम गलत लिखे हुए हैं।", None),
        ("Driver को airport का address भेज दो।", "Okay, done."),
        ("Stage की lights को एक बार check कर लेना।", None),
    ],
}
