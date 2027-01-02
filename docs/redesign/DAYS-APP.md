# DAYS-APP: events of several days on the phone

Shown only when `GET /capabilities` says `eventDays`. With it off, and for every one-day event, the pages are as before.

## What is there
- **Making an event:** "One day / Several days" after the title; who can see it; a suggestion (the server's names and distances) or our family's way or empty; day cards (name, date, time, place, note, who is invited) with add, remove and up/down. The first date fills the others by the template's distance. "Keep this for next time?" after saving.
- **Event page:** first to last date, the reader's programs, one answer each, "I'm coming to all", answering for a relative per program, past programs quiet, "Who's coming" per program, "Change the programs" in the menu. A list changed by somebody else is merged with what was typed.
- **Calendar, list, Home, search:** one entry showing the reader's next program; on the month page a thin gold line over the reader's own days only (joined between neighbouring days of one event).
- Code: `lib/services/event_days.dart`, `lib/screens/events/days/`.

## Repairs after review 119 (FIX-120)
- A relative's answer sends `seenVersion`. After `EVENT_CHANGED` the sheet (and the organizer's list) shows the new day and time, and the person is asked again.
- The month marks and lists an event only on `schedule.dates` (`[{date, solarDate}]`, the reader's own days, each once). **Needs the server to send it**; without it only first, last and next are marked.

## Limits
- Answers to a program are not queued offline; a failure is said.
- No "remind" button on the per-program list.
- A list is offered for keeping only right after making the event.
- Lists of several families (`/me/events`) give only `lastDate`, so they show the span and not the next program.

## Tests
`test/event_days_116_test.dart` (rules), `test/event_days_116_pictures_test.dart` (pictures; `--dart-define=UI_SNAPSHOT_DIR=...`). Made-up server: `test/support/days_server.dart`.

## New Nepali sentences (for review)
- कार्यक्रमको सूची बदल्ने
- अर्को सुझावबाट सुरु गर्ने
- कार्यक्रमको सूची बनाउनुहोस्।
- यो सूची हटाएर फेरि सुरु गर्ने?
- फेरि सुरु
- नाम छोटो लेख्नुहोस्।
- मिति छान्नुहोस्।
- यो कार्यक्रम सूचीबाट हटाउने?
- अर्को कार्यक्रम थप्नुहोस्
- बोलाइएका सबै
- $count जना छानिएका
- कार्यक्रम $number
- कार्यक्रम $number माथि सार्नुहोस्
- कार्यक्रम $number तल सार्नुहोस्
- कार्यक्रम $number हटाउनुहोस्
- मिति
- समय (नेपाल)
- समय हटाउनुहोस्
- ठाउँ
- टिपोट
- कसलाई बोलाउने
- केही मानिस मात्र
- भयो
- यो तरिका हटाउने?
- सूची
- $name हटाउनुहोस्
- कसरी सुरु गर्ने?
- हाम्रो परिवारको तरिका
- सुझावहरू आउन सकेनन्। (कारण)
- खाली सूचीबाट
- छोटो नाम लेख्नुहोस्।
- अर्को पटकका लागि राखियो।
- अर्को पटकका लागि राख्ने?
- कार्यक्रमका नाम र दिनको दूरी मात्र राखिन्छ। मानिस र ठाउँ राखिँदैन।
- (पहिलो मिति) देखि (अन्तिम मिति) सम्म
- अर्को: $words
- अरू कसैले सूची बदल्नुभयो। तपाईंले फेर्नुभएको कुरा जस्ताको तस्तै छ। हेरेर फेरि सुरक्षित गर्नुहोस्।
- तपाईंले फेरेको एउटा कार्यक्रम उहाँले हटाउनुभएको थियो। त्यो सूचीमा राखिएको छ। नचाहिए हटाउनुहोस्।
- सुरक्षित नगरी जाने?
- जानुहोस्
- कार्यक्रमको सूची
- बोलाइएकाहरूको सूची आएन।
- सुरक्षित गर्नुहोस्
- कार्यक्रम $count
- घरका समेत (संख्या) जना
- यो कार्यक्रम फेरियो। एक पटक हेरेर जवाफ दिनुहोस्।
- यो कार्यक्रम अब सूचीमा छैन।
- जवाफ दिएपछि मिति वा समय फेरियो। फेरि हेर्नुहोस्।
- कार्यक्रम $count को जवाफ
- म सबैमा आउँछु
- कार्यक्रमको सूचीमा केही मिलेन। नाम र मिति हेर्नुहोस्।
- छानिएका एक जना यो कार्यक्रममा बोलाइएका छैनन्।
- अरू कसैले सूची बदल्नुभयो। नयाँ सूची हेर्नुहोस्।
- परिवारका धेरै तरिका राखिसकिए। पुरानो एउटा हटाउनुहोस्।
- यो तरिका अब छैन।
- एक दिन
- धेरै दिन
