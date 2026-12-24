import type { Metadata } from 'next';
import Link from 'next/link';
import {
  PublicHelpNotice,
  PublicInfoPage,
  readPublicHelpEmail,
} from '../../components/PublicInfoPage';

export const dynamic = 'force-dynamic';

export const metadata: Metadata = {
  title: 'Privacy policy draft · Nepali Bansawali',
  robots: { index: false, follow: false },
};

export default function PrivacyPage() {
  const helpEmail = readPublicHelpEmail();

  return (
    <PublicInfoPage
      titleEn="Privacy policy"
      titleNe="गोपनीयता नीति"
      current="privacy"
    >
      <section id="english" lang="en" className="space-y-5 text-sm leading-6 text-slate-800">
        <p>
          Nepali Bansawali is a private family-tree, events, and messaging app. We do not show adverts, do not sell personal data, and disable Firebase automatic analytics collection.
        </p>

        <h2 className="text-base font-semibold text-slate-900">What information the app stores</h2>
        <ul className="list-disc space-y-1.5 pl-5">
          <li><strong>Account and sign-in:</strong> Your phone number or email address, hashed sign-in sessions, device platform/label, optional push notification token, preferred language, and policy agreements.</li>
          <li><strong>Family tree records:</strong> Names (Nepali and English), family links (parents, spouses), birth and death dates/places, optional heritage details (gotra, kuldevata, mool ghar), occupation, education, biography, and profile photo.</li>
          <li><strong>Optional household map:</strong> Only if you choose to share it, an approximate location rounded to 0.1 degree (never exact GPS coordinates).</li>
          <li><strong>Events and replies:</strong> Event title, date, place, invited people, replies (including replies given on behalf of a relative without the app), and event photos.</li>
          <li><strong>Messages and community:</strong> Direct and group chat messages, photos, and recorded voice notes; community posts, comments, likes/reactions, and photos. Video reels and calling are only available when enabled on the server.</li>
          <li><strong>Claims, disputes, and requests:</strong> Link requests, profile claims, change requests, optional evidence photos, and content reports with the reason you entered.</li>
          <li><strong>Optional usage counts:</strong> Only when server analytics are turned on, the app can record pseudonymous counts (hashed account key, no names, no message text, no contacts). Known minors are excluded, and you can opt out in Profile privacy settings.</li>
        </ul>

        <h2 className="text-base font-semibold text-slate-900">Who can see your details</h2>
        <p>
          Your family details follow the visibility choices set on your profile and the confirmed links in the tree. However, <strong>authorized family administrators, branch reviewers, and moderators</strong> can also see records, claims, and reported content when needed to verify links, review disputes, handle reports, and keep the app safe.
        </p>

        <h2 className="text-base font-semibold text-slate-900">Device permissions</h2>
        <ul className="list-disc space-y-1.5 pl-5">
          <li><strong>Internet:</strong> Required to sign in and sync with your family server.</li>
          <li><strong>Notifications (optional):</strong> Used to tell you about messages and events when the app is closed.</li>
          <li><strong>Microphone (optional):</strong> Used only when you tap to record a voice message in chat.</li>
          <li><strong>Photos:</strong> Chosen through Android&apos;s own photo picker when you upload a picture.</li>
        </ul>

        <h2 className="text-base font-semibold text-slate-900">Service providers used by the server</h2>
        <p>
          Depending on how the server is configured, the app may pass data to: an SMS or email provider (to send sign-in codes), Firebase Cloud Messaging (to deliver push notifications you turn on), private S3-compatible object storage (to store uploaded photos, voice notes, and evidence), and a malware scanner for uploads.
        </p>

        <h2 className="text-base font-semibold text-slate-900">How long information is kept</h2>
        <ul className="list-disc space-y-1.5 pl-5">
          <li>Expired or revoked sessions: purged after 30 days.</li>
          <li>Inactive push tokens and invite destination hashes: cleared after 90 days.</li>
          <li>In-app notification inbox items: purged after 1 year.</li>
          <li>Removed community posts and comments (without replies or open cases): purged after 180 days.</li>
          <li>Resolved reports, appeals, escalations, and personal notes on closed claims/change/link requests: held/redacted after 2 years.</li>
          <li>Evidence attached to disputed claims: held for up to 3 years (1,095 days).</li>
          <li>Closed group chats: deleted 90 days after closing unless held for a report or legal hold. Direct chats: deleted once every participant deletes them (and not under a hold).</li>
          <li>Pseudonymous usage counts (when enabled): default retention 395 days.</li>
          <li>Family tree records and non-content audit logs stay to keep the family record intact.</li>
        </ul>

        <h2 className="text-base font-semibold text-slate-900">Deleting your account and getting help</h2>
        <p>
          See{' '}
          <Link href="/delete-account" className="font-semibold text-maroon-800 underline underline-offset-2">
            Delete your account
          </Link>{' '}
          for step-by-step instructions. You can also contact us here once help email is configured:
        </p>
        <div className="rounded-xl border border-slate-200 bg-slate-50 p-4">
          <PublicHelpNotice email={helpEmail} lang="en" />
        </div>
      </section>

      <hr className="border-slate-200" />

      <section id="nepali" lang="ne" className="space-y-5 text-sm leading-7 text-slate-800">
        <p>
          नेपाली वंशावली एउटा निजी पारिवारिक वंशवृक्ष, कार्यक्रम र सन्देश एप हो। हामी विज्ञापन देखाउँदैनौं, व्यक्तिगत विवरण बेच्दैनौं, र स्वतः चल्ने विज्ञापन ट्र्याकर राख्दैनौं।
        </p>

        <h2 className="text-base font-semibold text-slate-900">एपले के विवरण राख्छ</h2>
        <ul className="list-disc space-y-1.5 pl-5">
          <li><strong>खाता र साइन इन:</strong> फोन नम्बर वा इमेल, सुरक्षित सत्र, यन्त्रको नाम/प्रकार, तपाईंले खोलेमा सूचना टोकन, भाषा छनौट र नियम स्वीकृति।</li>
          <li><strong>वंशवृक्ष अभिलेख:</strong> नेपाली र अङ्ग्रेजी नाम, पारिवारिक सम्बन्ध (आमाबुवा, श्रीमान्/श्रीमती), जन्म/निधन मिति र स्थान, ऐच्छिक विवरण (गोत्र, कुलदेवता, मूलघर), पेसा, शिक्षा, जीवनी र फोटो।</li>
          <li><strong>ऐच्छिक घर नक्सा:</strong> तपाईंले चाहे मात्र अनुमानित स्थान (०.१ डिग्रीमा गोल गरिएको; सटीक GPS कहिल्यै होइन)।</li>
          <li><strong>कार्यक्रम र जवाफ:</strong> कार्यक्रमको नाम, मिति, स्थान, निम्ता गरिएका व्यक्ति, जवाफ (एप नभएका आफन्तको तर्फबाट दिइएको सहित) र कार्यक्रमका तस्बिर।</li>
          <li><strong>सन्देश र समुदाय:</strong> निजी र समूह च्याट, तस्बिर र आवाज सन्देश; समुदाय पोस्ट, टिप्पणी, मन पर्‍यो र तस्बिर।</li>
          <li><strong>दावी, विवाद र उजुरी:</strong> जोडिने अनुरोध, प्रोफाइल दावी, परिवर्तन अनुरोध, ऐच्छिक प्रमाण तस्बिर र उजुरीको कारण।</li>
          <li><strong>ऐच्छिक प्रयोग गणना:</strong> सर्भरमा खोलिए मात्र नाम र सन्देशबिनाको सुरक्षित गणना राखिन्छ। नाबालकको गणना राखिँदैन, र तपाईंले गोपनीयता सेटिङबाट बन्द गर्न सक्नुहुन्छ।</li>
        </ul>

        <h2 className="text-base font-semibold text-slate-900">तपाईंको विवरण कसले देख्न सक्छ</h2>
        <p>
          तपाईंको विवरण तपाईंले रोजेको गोपनीयता सेटिङ र प्रमाणित सम्बन्धअनुसार देखिन्छ। तर, <strong>जिम्मेवार व्यवस्थापक र समीक्षकहरूले</strong> सम्बन्ध प्रमाणित गर्न, विवाद सुल्झाउन र उजुरी जाँच्न आवश्यक विवरण देख्न सक्छन्।
        </p>

        <h2 className="text-base font-semibold text-slate-900">फोनका अनुमतिहरू</h2>
        <ul className="list-disc space-y-1.5 pl-5">
          <li><strong>इन्टरनेट:</strong> साइन इन गर्न र परिवारको विवरण जोड्न।</li>
          <li><strong>सूचना (ऐच्छिक):</strong> एप बन्द हुँदा सन्देश र कार्यक्रमको खबर दिन।</li>
          <li><strong>माइक्रोफोन (ऐच्छिक):</strong> च्याटमा आवाज सन्देश रेकर्ड गर्न थिच्दा मात्र।</li>
          <li><strong>तस्बिर:</strong> फोनको आफ्नै तस्बिर छान्ने विन्डोबाट छानिन्छ।</li>
        </ul>

        <h2 className="text-base font-semibold text-slate-900">विवरण कति समय राखिन्छ</h2>
        <ul className="list-disc space-y-1.5 pl-5">
          <li>सकिएका सत्र: ३० दिनपछि हटाइन्छन्।</li>
          <li>पुराना सूचना टोकन र निम्ता ठेगानाका ह्यास: ९० दिनपछि हटाइन्छन्।</li>
          <li>एपभित्रका सूचनाहरू: १ वर्षपछि हटाइन्छन्।</li>
          <li>हटाइएका पोस्ट र टिप्पणी (जवाफ वा उजुरी नभएका): १८० दिनपछि हटाइन्छन्।</li>
          <li>समाधान भएका उजुरी र बन्द अनुरोधका व्यक्तिगत विवरण: २ वर्षपछि हटाइन्छन्।</li>
          <li>विवादित दावीको प्रमाण: ३ वर्ष (१,०९५ दिन) सम्म राखिन्छ।</li>
          <li>बन्द भएका समूह च्याट: ९० दिनपछि हटाइन्छन् (उजुरी वा रोक्का नभएमा)। निजी च्याट दुवैले मेटाएपछि हट्छ।</li>
          <li>वंशवृक्ष अभिलेख र सामग्रीरहित सुरक्षा अडिट अभिलेख सुरक्षित रहन्छन्।</li>
        </ul>

        <h2 className="text-base font-semibold text-slate-900">खाता हटाउने र सहायता</h2>
        <p>
          चरणहरू हेर्न{' '}
          <Link href="/delete-account" className="font-semibold text-maroon-800 underline underline-offset-2">
            खाता हटाउने पृष्ठ
          </Link>{' '}
          खोल्नुहोस्।
        </p>
        <div className="rounded-xl border border-slate-200 bg-slate-50 p-4">
          <PublicHelpNotice email={helpEmail} lang="ne" />
        </div>
      </section>
    </PublicInfoPage>
  );
}
