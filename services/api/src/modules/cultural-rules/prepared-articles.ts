import type { FamilyTopic } from './family-texts';

/**
 * OUR-ROOTS: short general articles for "Learn". An admin adds them as DRAFTS (addPrepared); a second person must
 * check each one before anybody reads it. They speak about customs in general and never about this family: no gotra,
 * kuldevta, village or date is claimed for anyone. Every statement comes from the sources listed with the article.
 */
interface PreparedArticle {
  slug: string;
  category: 'HERITAGE' | 'CEREMONY' | 'FESTIVAL';
  titleNepali: string;
  titleEnglish: string;
  contentNepali: string;
  contentEnglish: string;
  sources: readonly { name: string; url: string }[];
}

const KANE = {
  name: 'P. V. Kane, History of Dharmasastra, Vol. II Part I, pp. 479–487',
  url: 'https://archive.org/details/HistoryOfDharmasastraancientAndMediaevalReligiousAndCivilLawV.2.1',
};
const MAHABHARATA = {
  name: 'Mahabharata, Santi Parva, English translation by K. M. Ganguli (Parasara speaks to Janaka)',
  url: 'https://www.wisdomlib.org/hinduism/book/the-mahabharata-mohan/d/doc826255.html',
};
const DEWALI_STUDY = {
  name: 'Budhathoki (2026), study of Dewali (kul puja) in one lineage in Dhankuta, IRJMMC',
  url: 'https://www.nepjol.info/index.php/irjmmc/article/download/97175/73680/280913',
};
const DIGU_STUDY = {
  name: 'Tina Manandhar (2019), Digu Puja, Nepalese Culture XIII, Tribhuvan University',
  url: 'https://nepjol.info/index.php/nc/article/download/27506/22757/81724',
};
const CHRONICLES = { name: 'Wikipedia: Chronicles of Nepal', url: 'https://en.wikipedia.org/wiki/Chronicles_of_Nepal' };

export const PREPARED_ARTICLES: readonly PreparedArticle[] = [
  {
    slug: 'learn-what-is-gotra', category: 'HERITAGE',
    titleNepali: 'गोत्र भनेको के हो?', titleEnglish: 'What is a gotra?',
    contentNepali: `गोत्रले परम्पराअनुसार आफ्नो वंश कुन प्राचीन ऋषिसँग जोडिन्छ भन्ने बताउँछ। कसैले “म फलानो गोत्रको हुँ” भन्दा आफ्नो वंश बाबु, हजुरबुबा हुँदै त्यही ऋषिसम्म पुग्छ भन्ने मानिन्छ।

धेरै पुरानो वेद ऋग्वेदमा “गोत्र” शब्द गाईको गोठ वा गाईको बथानका लागि पनि आएको छ। पछि यसको अर्थ सँगै जोडिएका मानिसहरूको समूह भयो।

मूल गोत्र कति थिए भन्नेमा एउटै कुरा छैन। महाभारतको एउटा ठाउँमा सुरुमा चार गोत्र मात्र थिए भनिएको छ। बौधायनको पुरानो ग्रन्थमा आठ ऋषिका सन्तानलाई गोत्र भनिएको छ, र गोत्रहरू हजारौँ छन् पनि भनिएको छ।

आफ्नो गोत्र मानिसले आमाबुबा र घरका जेठाबाठाबाट सुनेर थाहा पाउँछ। त्यसैले थाहा नभए घरका पाकालाई सोध्नु राम्रो। थर हेरेर अनुमान गर्नु ठीक हुँदैन।`,
    contentEnglish: `By tradition, a gotra tells which ancient sage a family line is connected to. When someone says "I am of this gotra", it means their line is held to go back, from father to father, to that sage.

In the Rigveda, one of the oldest texts, the word gotra is also used for a cowshed or a herd of cows. Later it came to mean a group of people who belong together.

The old books do not agree on how many gotras there were at first. One passage of the Mahabharata says there were only four. An old text by Baudhayana calls the children of eight sages gotras, and also says that there are thousands of gotras.

A person knows their gotra because their parents and elders told them. So if you do not know yours, ask the elders at home. It is better not to guess it from a surname.`,
    sources: [KANE, MAHABHARATA, { name: 'Wisdom Library: Gotra', url: 'https://www.wisdomlib.org/definition/gotra' }],
  },
  {
    slug: 'learn-what-is-pravar', category: 'HERITAGE',
    titleNepali: 'प्रवर भनेको के हो?', titleEnglish: 'What is a pravar?',
    contentNepali: `प्रवर भनेको गोत्रसँगै सम्झिइने पुराना ऋषिहरूको नाम हो।

“प्रवर” शब्दको अर्थ छान्नु वा बोलाउनु हो। पुराना यज्ञमा अग्निलाई बोलाउँदा यज्ञ गर्नेका प्रसिद्ध ऋषि-पुर्खाको नाम लिइन्थ्यो। पछि तिनै नामहरूको समूहलाई प्रवर भन्न थालियो।

एउटा गोत्रसँग एक, दुई, तीन वा पाँच ऋषिको नाम जोडिएको हुन्छ। पुराना ग्रन्थअनुसार चार जनाको प्रवर हुँदैन। धेरै गोत्रमा तीन जनाको नाम हुन्छ।

प्रवरको सूची सबै ग्रन्थमा एउटै छैन। नाम र तिनको क्रम ग्रन्थअनुसार फरक पर्छन्। त्यसैले किताब वा इन्टरनेटमा भेटिएको सूचीलाई आफ्नो घरको प्रवर ठान्नु हुँदैन।

दैनिक सन्ध्या गर्नेहरू अझै पनि आफ्नो गोत्र र प्रवर भन्ने गर्छन्। तपाईंको घरमा प्रवर कसरी भनिन्छ, घरका पाका वा पुरोहितलाई सोध्नुहोस्। जस्तो सुन्नुहुन्छ, त्यस्तै लेखेर राख्नुहोस्।`,
    contentEnglish: `A pravar is the set of old sages whose names are remembered together with a gotra.

The word pravar means choosing or calling. In the old fire rituals, the fire god Agni was called by naming the famous sages among the worshipper's ancestors. Later the set of names itself was called the pravar.

A gotra has the names of one, two, three or five sages with it. The old books say it is never four. Many gotras have three names.

The lists are not the same in every book. The names and their order can differ. So a list found in a book or on the internet should not be taken as your own family's pravar.

People who say the daily sandhya prayer still say their gotra and pravar in it. Ask the elders of your home, or the family priest, how your pravar is said. Write it down just as you hear it.`,
    sources: [KANE, { name: 'Wisdom Library: Pravara', url: 'https://www.wisdomlib.org/definition/pravara' }],
  },
  {
    slug: 'learn-vansha-and-kul', category: 'HERITAGE',
    titleNepali: 'वंश र कुल', titleEnglish: 'Vansha and kul',
    contentNepali: `हामी वंश र कुल दुवै शब्द परिवारका लागि बोल्छौँ। दुवै शब्द संस्कृतबाट आएका हुन्।

“वंश” को एउटा अर्थ बाँस पनि हो। पुराना ग्रन्थमा यही शब्द एकपछि अर्को पुस्ताको नामावलीका लागि पनि चलेको छ। गुरुहरूको क्रम बताउने सूचीलाई पनि वंश भनिएको छ। अहिले वंश भन्नाले पुर्खादेखि हामीसम्म आएको लहर बुझिन्छ।

“कुल” को अर्थ परिवार, घराना वा वंश हो। त्यसैले परिवारको देवतालाई कुलदेवता भनिन्छ।

यी शब्दको अर्थ सबै ठाउँमा ठ्याक्कै एउटै हुँदैन। शब्दकोशमा कुलको अर्थ कतै एउटा परिवार, कतै पूरै वंश लेखिएको छ। गोत्र फेरि अर्कै कुरा हो। त्यसले वंशलाई कुनै प्राचीन ऋषिसँग जोड्छ।

तपाईंको घरमा यी शब्द कसरी बोलिन्छ? घरका पाकालाई सोध्नुहोस्।`,
    contentEnglish: `We use both words, vansha and kul, when we speak about family. Both come from Sanskrit.

One meaning of vansha is bamboo. In the old books the same word is also used for a list of names, one generation after another. A list of teachers, each one taught by the one before, was called a vansha too. Today vansha means the line that runs from our ancestors down to us.

Kul means family, house or lineage. That is why the deity of a family is called kuldevta.

The words do not mean exactly the same everywhere. Dictionaries explain kul sometimes as one family, and sometimes as a whole lineage. Gotra is something else again. It connects a line to an ancient sage.

How are these words used in your home? Ask your elders.`,
    sources: [
      { name: 'Wisdom Library: Vamsha', url: 'https://www.wisdomlib.org/definition/vamsha' },
      { name: 'Wisdom Library: Kula', url: 'https://www.wisdomlib.org/definition/kula' },
      CHRONICLES, KANE,
    ],
  },
  {
    slug: 'learn-kuldevta-and-kul-puja', category: 'HERITAGE',
    titleNepali: 'कुलदेवता र कुलपूजा', titleEnglish: 'Kuldevta and kul puja',
    contentNepali: `कुलदेवता भनेको परिवार वा वंशको देवता हो। धेरैले कुलदेवताले घरपरिवारको रक्षा गर्छन् भन्ने विश्वास गर्छन्।

कुलदेवताको पूजालाई धेरै ठाउँमा कुलपूजा वा देवाली भनिन्छ। यो तिहारको दीपावली होइन। यस दिन टाढा टाढा बस्ने दाजुभाइ र उनीहरूका परिवार एकै ठाउँमा भेला हुन्छन्।

चलन सबैको एउटै छैन। एउटा अध्ययनअनुसार देवाली पूजा गर्ने परिवारहरूले तीन, पाँच वा बाह्र वर्षमा एक पटक गर्छन्। नेवार समुदायमा यस्तै पूजालाई दिगु पूजा भनिन्छ, र त्यो हरेक वर्ष हुन्छ। धनकुटाको एउटा वंशले भने तीन वर्षमा एक पटक गर्ने गरेको अर्को अध्ययनमा लेखिएको छ।

कुन देवता, कहाँ र कहिले पुज्ने भन्ने कुरा आफ्नै परिवारको चलनले बताउँछ। अरूको चलन हेरेर आफ्नो अनुमान नगर्नुहोस्। घरका पाकालाई सोध्नुहोस् र उहाँहरूले भनेको कुरा लेखेर राख्नुहोस्।`,
    contentEnglish: `A kuldevta is the deity of a family or lineage. Many people believe that the kuldevta protects the household.

In many places the worship of the kuldevta is called kul puja or Dewali. This is not the festival of lights in Tihar. On this day relatives of one lineage who live far apart come together in one place.

The custom is not the same for everyone. One study says that families who keep Dewali puja do it once in three, five or twelve years. Among the Newars a similar worship is called Digu puja, and it is held every year. Another study describes one lineage in Dhankuta that gathers once every three years.

Which deity is worshipped, where and when, is told by each family's own custom. Please do not guess yours from what others do. Ask your elders and write down what they say.`,
    sources: [DEWALI_STUDY, DIGU_STUDY, { name: 'Wisdom Library: Kuladevata', url: 'https://www.wisdomlib.org/definition/kuladevata' }],
  },
  {
    slug: 'learn-sage-kashyap', category: 'HERITAGE',
    titleNepali: 'कश्यप ऋषि को थिए?', titleEnglish: 'Who was the sage Kashyap?',
    contentNepali: `कश्यप पुराना ग्रन्थमा धेरै पटक नाम आउने ऋषि हुन्। उनलाई सप्तर्षि, अर्थात् सात ऋषिमध्ये एक मानिन्छ। ऋग्वेदका केही सूक्त उनको नाममा छन्।

संस्कृतमा “कश्यप” शब्दको अर्थ कछुवा पनि हो।

कश्यपबारे कथाहरू एउटै छैनन्। धेरै कथामा उनी मरीचिका छोरा हुन्। रामायणको एउटा ठाउँमा भने कुरा फरक छ। कतै उनकी आठ पत्नी भनिएको छ, कतै तेह्र। पुराणका कथामा देवता, दानव, नाग, चरा र अरू धेरै प्राणी उनकै सन्तान भनिएका छन्। यी धार्मिक कथा हुन्, लेखिएको इतिहास होइनन्।

महाभारतको एउटा ठाउँमा सुरुका चार गोत्रमध्ये एउटा कश्यप भनिएको छ। कश्यप गोत्र भन्नेहरूले परम्पराअनुसार आफ्नो वंश यिनै ऋषिसँग जोड्छन्।

तपाईंको आफ्नै गोत्र के हो भन्ने कुरा यो लेखले बताउँदैन। त्यो घरका पाकालाई सोध्नुहोस्।`,
    contentEnglish: `Kashyap is a sage whose name comes up many times in the old books. He is counted among the Saptarshi, the seven sages. Some hymns of the Rigveda carry his name.

In Sanskrit the word kashyap also means a tortoise.

The stories about him do not agree with each other. In many of them he is the son of Marichi, but one passage of the Ramayana tells it differently. Some books say he had eight wives and others say thirteen. In the Puranas, gods, demons, serpents, birds and many other beings are his children. These are religious stories, not written history.

One passage of the Mahabharata names Kashyap among the first four gotras. By tradition, people of the Kashyap gotra connect their line to this sage.

This article cannot tell you what your own gotra is. Ask the elders of your home.`,
    sources: [
      { name: 'Wisdom Library: Kashyapa (Puranic Encyclopedia and dictionaries)', url: 'https://www.wisdomlib.org/definition/kashyapa' },
      { name: 'Wikipedia: Kashyapa', url: 'https://en.wikipedia.org/wiki/Kashyapa' }, MAHABHARATA,
    ],
  },
  {
    slug: 'learn-how-a-bansawali-is-kept', category: 'HERITAGE',
    titleNepali: 'वंशावली कसरी राखिन्छ?', titleEnglish: 'How is a bansawali kept?',
    contentNepali: `वंशावली भनेको वंशका मानिसको नाम पुस्ताअनुसार राखिएको सूची हो।

नेपालमा राजाहरूका पुराना वंशावली छन्। गोपालराज वंशावली चौधौँ शताब्दीमा लेखिएको हो। यो पुरानो नेवारी भाषा र संस्कृतमा छ, र राष्ट्रिय अभिलेखालयमा राखिएको छ। यसका सुरुका केही पाना हराइसकेका छन्।

परिवारहरूले पनि आफ्नो वंशावली राख्छन्। पहिले धेरै कुरा मुखले सुनाएर नै सम्झिइन्थ्यो। अहिले धेरै परिवारले लेख्न र किताब छाप्न थालेका छन्। धनकुटाको एउटा वंशमा गरिएको अध्ययनअनुसार त्यहाँ सुनेका कुरा, लेखिएको वंशावली र कुलपूजा तीनैले वंशको सम्झना जोगाएका छन्।

हातले सारेको वा सम्झेर भनेको कुरामा फरक पर्न सक्छ। त्यसैले यी कुरा लेख्नु राम्रो:
• कसले भन्यो
• कहिले भन्यो
• कुन कुरा पक्का छैन

थाहा नभएको नाम वा मिति खाली छोड्नुहोस्। अनुमानले भर्नुभन्दा खाली राख्नु राम्रो।`,
    contentEnglish: `A bansawali is a list of the people of a lineage, kept generation by generation.

Nepal has old bansawalis of its kings. The Gopal Raj Vamshavali was written in the 14th century, in the old Newar language and Sanskrit. It is kept in the National Archives. Some of its first pages are lost.

Families keep their own bansawali too. In the past much of it was told by mouth and remembered. Now many families write it down and print books. A study of one lineage in Dhankuta found that three things keep the memory of the line alive there: what is told, the written bansawali, and the kul puja.

Things copied by hand or told from memory can differ. So it is good to write down:
• who told it
• when they told it
• what is not certain

Leave a name or date empty if nobody knows it. Empty is better than a guess.`,
    sources: [
      { name: 'Wikipedia: Gopal Raj Vamshavali', url: 'https://en.wikipedia.org/wiki/Gopal_Raj_Vamshavali' }, CHRONICLES, DEWALI_STUDY,
      { name: 'Kantipur, 17 May 2025: a family’s bansawali printed as a book', url: 'https://ekantipur.com/literature/2025/05/17/genealogy-of-ramdikote-punwar-khadka-in-the-book-41-38.html' },
      { name: 'Adhikari and Gellner, on family histories in Nepal now being written down (Oxford)', url: 'https://ora.ox.ac.uk/objects/uuid:8da0f2bd-c8ee-482e-8f85-e5950fead247' },
    ],
  },
  {
    slug: 'learn-sixteen-sanskars', category: 'CEREMONY',
    titleNepali: 'सोह्र संस्कार, छोटकरीमा', titleEnglish: 'The sixteen sanskars in short',
    contentNepali: `संस्कार भनेको जीवनका ठूला मोडमा गरिने धार्मिक कर्म हो। धेरैले सोह्र संस्कार भन्छन्।

तर गन्ती र नाम सबै ग्रन्थमा एउटै छैनन्। गौतमको धर्मसूत्रमा चालीस संस्कार छन्। अरू ग्रन्थमा बाह्रदेखि अठारसम्म भेटिन्छन्। अहिले धेरै चल्ने एउटा सूची यस्तो छ:

१. गर्भाधान, २. पुंसवन, ३. सीमन्तोन्नयन: बच्चा जन्मनुअघि
४. जातकर्म: जन्मँदा
५. नामकरण (न्वारान): नाम राख्ने
६. निष्क्रमण: पहिलो पटक घरबाहिर लैजाने
७. अन्नप्राशन (पास्नी): पहिलो पटक अन्न खुवाउने
८. चूडाकरण: कपाल काट्ने
९. कर्णवेध: कान छेड्ने
१०. विद्यारम्भ: अक्षर सिक्न सुरु गर्ने
११. उपनयन (व्रतबन्ध): जनै लगाउने
१२. वेदारम्भ, १३. केशान्त, १४. समावर्तन: पढाइका बेलाका
१५. विवाह
१६. अन्त्येष्टि: मृत्युपछि

अर्को सूचीमा निष्क्रमण, कर्णवेध र विद्यारम्भ छैनन्। त्यसमा वेद पढ्दाका चार व्रत गनिएका छन्। सबै परिवारले सबै संस्कार गर्दैनन्। आफ्नो घरको चलन पाकालाई सोध्नुहोस्।`,
    contentEnglish: `Sanskars are religious rites held at the big turning points of a life. People often speak of sixteen.

But the number and the names are not the same in every book. The Gautama Dharmasutra has forty. Other texts have from twelve to eighteen. One list that is often used today is:

1. Garbhadhan, 2. Punsavan, 3. Simantonnayan: before the birth
4. Jatakarma: at birth
5. Namkaran (Nwaran): giving the name
6. Nishkraman: the first time outside the house
7. Annaprashan (Pasni): the first rice
8. Chudakaran: cutting the hair
9. Karnavedh: piercing the ears
10. Vidyarambha: starting to learn letters
11. Upanayan (Bratabandha): the sacred thread
12. Vedarambha, 13. Keshanta, 14. Samavartan: in the years of study
15. Vivaha: marriage
16. Antyeshti: after death

Another list leaves out Nishkraman, Karnavedh and Vidyarambha. It counts four vows taken while studying the Vedas instead. Not every family keeps every sanskar. Ask your elders what is done in your home.`,
    sources: [
      { name: 'Heart of Hinduism (ISKCON Educational Services): Hindu rites of passage', url: 'https://iskconeducationalservices.org/HoH/further-information-and-teaching-resources-secondary/fact-sheets/hindu-rites-of-passage/' },
      { name: 'INFLIBNET course book: Sixteen Samskaras', url: 'https://ebooks.inflibnet.ac.in/icp05/?p=37' },
      { name: 'Wikipedia: Samskara (rite of passage)', url: 'https://en.wikipedia.org/wiki/Samskara_(rite_of_passage)' },
    ],
  },
  {
    slug: 'learn-dashain', category: 'FESTIVAL',
    titleNepali: 'दसैँ', titleEnglish: 'Dashain',
    contentNepali: `दसैँ नेपालको सबैभन्दा लामो हिन्दू पर्व हो। यो देवी दुर्गाको पूजा गर्ने र परिवार भेला हुने पर्व हो। टाढा बसेका धेरै मानिस यही बेला घर फर्कन्छन्।

पहिलो दिन घटस्थापना हुन्छ। त्यस दिन राखिएको कलशको नौ दिनसम्म पूजा गरिन्छ, र जमरा उमारिन्छ। फूलपाती, महाअष्टमी र महानवमी यसका अरू ठूला दिन हुन्।

दसौँ दिन विजया दशमी हो। यस दिन ठूलाबडाले सानालाई टीका र जमरा लगाइदिएर आशीर्वाद दिन्छन्। टीका दही, चामल र रातो अबिर मिलाएर बनाइन्छ। त्यस दिन टीका लगाउन नपाए कोजाग्रत पूर्णिमासम्म लगाउन सकिन्छ।

दसैँ किन मनाइन्छ भन्ने कथा एउटै छैन। एउटा कथामा दुर्गाले महिषासुरलाई जितिन्। अर्को कथामा रामले रावणलाई जिते। दुवै कथा असत्यमाथि सत्यको जितका हुन्।

पिङ, चङ्गा र मीठो खानेकुरा पनि दसैँका सम्झना हुन्। तपाईंको घरमा दसैँ कसरी मनाइन्थ्यो?`,
    contentEnglish: `Dashain is the longest Hindu festival in Nepal. It is a time to worship the goddess Durga and to come together as a family. Many people who live far away go home for it.

It begins with Ghatasthapana. A holy water pot is set up that day and worshipped for nine days, and jamara, young yellow barley shoots, is grown. Phulpati, Maha Ashtami and Maha Navami are other big days.

The tenth day is Vijaya Dashami. Elders give tika and jamara to the younger ones, with their blessing. Tika is made from yogurt, rice and red powder. Those who cannot receive it that day can do so until Kojagrat Purnima, the full moon.

There is more than one story behind Dashain. In one, Durga defeats the demon Mahishasur. In another, Ram defeats Ravan. Both tell of good winning over evil.

Swings, kites and good food are part of Dashain too. How was Dashain kept in your home?`,
    sources: [
      { name: 'Nepal Tourism Board: Dashain', url: 'https://ntb.gov.np/dashain' },
      { name: 'The Kathmandu Post, 12 October 2024', url: 'https://kathmandupost.com/national/2024/10/12/vijaya-dashami-festival-celebration-today' },
      { name: 'The Himalayan Times: Vijaya Dashami', url: 'https://thehimalayantimes.com/nepal/vijaya-dashami-the-main-day-of-dashain-being-celebrated-across-the-country' },
      { name: 'Wikipedia: Dashain', url: 'https://en.wikipedia.org/wiki/Dashain' },
    ],
  },
  {
    slug: 'learn-tihar', category: 'FESTIVAL',
    titleNepali: 'तिहार', titleEnglish: 'Tihar',
    contentNepali: `तिहार पाँच दिनको बत्तीको पर्व हो। यसलाई यमपञ्चक पनि भनिन्छ। यो पर्वमा देवीदेवतासँगै हाम्रो साथ दिने पशुपन्छी पनि सम्झिइन्छन्।

पहिलो दिन काग तिहार हो। कागलाई खानेकुरा दिइन्छ। दोस्रो दिन कुकुर तिहार हो। कुकुरलाई टीका र माला लगाएर मीठो खानेकुरा दिइन्छ।

तेस्रो दिन बिहान गाईको पूजा हुन्छ। साँझ घर सफा गरेर बत्ती बालिन्छ र लक्ष्मीको पूजा गरिन्छ। चौथो दिन गोरुको पूजा हुन्छ। नेवार समुदायले त्यस दिन म्हपूजा गर्छ, जसमा आफ्नै शरीर र जीवनको पूजा गरिन्छ।

पाँचौँ दिन भाइटीका हो। दिदीबहिनीले दाजुभाइलाई टीका लगाइदिन्छन् र लामो आयुको कामना गर्छन्। दाजुभाइले उपहार दिन्छन्।

केटाकेटी र युवा घरघरमा गएर देउसी र भैलो खेल्छन्। सेलरोटी पकाइन्छ।

चलन ठाउँअनुसार फरक हुन्छ। तराईमा यो पर्वलाई दीपावली भनिन्छ। तपाईंको घरमा के के गरिन्थ्यो?`,
    contentEnglish: `Tihar is a festival of lights that lasts five days. It is also called Yamapanchak. Along with the gods, people honour the birds and animals that live beside us.

The first day is Kaag Tihar, when crows are given food. The second is Kukur Tihar. Dogs get a tika, a garland and good things to eat.

On the third day the cow is worshipped in the morning. In the evening people clean the house, light lamps and worship Laxmi. On the fourth day the ox is worshipped. The Newars also hold Mha Puja that day, a worship of one's own body and life.

The fifth day is Bhai Tika. Sisters put tika on their brothers and pray for a long life for them. Brothers give gifts.

Children and young people go from house to house singing deusi and bhailo. Sel roti is made.

Customs differ from place to place. In the Terai the festival is called Deepawali. What was done in your home?`,
    sources: [
      { name: 'Nepal Tourism Board: Tihar', url: 'https://ntb.gov.np/tihar' },
      { name: 'Rubin Museum of Art, Swosti Rajbhandari Kayastha: Tihar, Festival of Lights', url: 'https://rubinmuseum.org/tihar-festival-of-lights/' },
      { name: 'SBS Nepali: Tihar', url: 'https://www.sbs.com.au/language/nepali/en/article/everything-you-need-to-know-about-tihar-nepals-five-day-festival/ej6yv2yul' },
    ],
  },
];

/** Suggestions for the weekly question, one per topic. They are added switched off. */
export const PREPARED_QUESTIONS: readonly { topic: FamilyTopic; textNepali: string; textEnglish: string }[] = [
  { topic: 'KULDEVTA', textNepali: 'हाम्रो कुलदेवता को हुनुहुन्छ, र पूजा कसरी गरिन्थ्यो?', textEnglish: 'Who is our kuldevta, and how was the worship done?' },
  { topic: 'VILLAGE', textNepali: 'हाम्रा पुर्खा कहाँबाट आएका हुन् भन्ने सुन्नुभएको छ?', textEnglish: 'What have you heard about where our ancestors came from?' },
  { topic: 'PRAVAR', textNepali: 'हाम्रो घरमा प्रवर कसरी भनिन्छ?', textEnglish: 'How is the pravar said in our home?' },
  { topic: 'CUSTOMS', textNepali: 'हाम्रो घरको कुन चलन तपाईंलाई सबैभन्दा मन पर्छ?', textEnglish: 'Which custom of our home do you like best?' },
  { topic: 'SURNAME', textNepali: 'हाम्रो थर कसरी रह्यो भन्ने कुनै कथा सुन्नुभएको छ?', textEnglish: 'Have you heard a story about how we got our surname?' },
];
