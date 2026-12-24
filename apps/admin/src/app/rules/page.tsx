import type { Metadata } from 'next';
import Link from 'next/link';
import {
  PublicHelpNotice,
  PublicInfoPage,
  readPublicHelpEmail,
} from '../../components/PublicInfoPage';

export const dynamic = 'force-dynamic';

export const metadata: Metadata = {
  title: 'Community rules draft · Nepali Bansawali',
  robots: { index: false, follow: false },
};

export default function RulesPage() {
  const helpEmail = readPublicHelpEmail();

  return (
    <PublicInfoPage
      titleEn="Community rules and safety standards"
      titleNe="समुदाय नियम र सुरक्षा मापदण्ड"
      current="rules"
    >
      <section id="english" lang="en" className="space-y-5 text-sm leading-6 text-slate-800">
        <p>
          Nepali Bansawali is a shared space for family members. Please treat every relative with respect and care.
        </p>

        <h2 className="text-base font-semibold text-slate-900">What is not allowed</h2>
        <ul className="list-disc space-y-1.5 pl-5">
          <li>Harassment, bullying, threats, hate speech, or personal attacks.</li>
          <li>Sexually explicit content, violence, or scams and spam.</li>
          <li>Pretending to be another person or inventing family links you know are false.</li>
          <li>Sharing another person&apos;s private phone number, address, or photos without asking.</li>
        </ul>

        <h2 className="text-base font-semibold text-slate-900">Child safety standards (zero tolerance)</h2>
        <p>
          We have zero tolerance for <strong>Child Sexual Abuse and Exploitation (CSAE)</strong> and <strong>Child Sexual Abuse Material (CSAM)</strong> in any form — text, photo, audio, or video. Any such content is removed immediately when reported or discovered, the account is suspended, and the owner/administrator must follow applicable legal reporting obligations.
        </p>

        <h2 className="text-base font-semibold text-slate-900">How to report or block</h2>
        <ul className="list-disc space-y-1.5 pl-5">
          <li><strong>Community posts and comments:</strong> Open the menu on the post or comment and choose <em>Report</em>.</li>
          <li><strong>Chat messages, photos, and voice notes:</strong> Press and hold the message (or open its menu) and choose <em>Report message</em>.</li>
          <li><strong>Blocking in chat:</strong> Open the menu in a direct conversation and choose <em>Block messages</em>. Blocking stops messages, calls, and shared event/profile photos between both accounts.</li>
          <li><strong>Wrong person linked to a profile:</strong> Tap the flag button on the person&apos;s page to open a link dispute for review.</li>
          <li><strong>Events and event photos:</strong> Open the menu on an event or photo viewer and choose <em>Report</em>.</li>
        </ul>

        <h2 className="text-base font-semibold text-slate-900">How reports are reviewed</h2>
        <p>
          Reports go to authorized moderators and administrators. Reporter identities are kept private from other members. Moderators can remove violating content, resolve reports, or suspend accounts. For community posts, members may submit an appeal if they believe a removal was a mistake.
        </p>

        <h2 className="text-base font-semibold text-slate-900">Safety contact</h2>
        <p>
          For urgent safety or child-safety concerns, or account help (see{' '}
          <Link href="/delete-account" className="font-semibold text-maroon-800 underline underline-offset-2">
            Delete your account
          </Link>
          ), use the help email below once configured by the owner:
        </p>
        <div className="rounded-xl border border-slate-200 bg-slate-50 p-4">
          <PublicHelpNotice email={helpEmail} lang="en" />
        </div>
      </section>

      <hr className="border-slate-200" />

      <section id="nepali" lang="ne" className="space-y-5 text-sm leading-7 text-slate-800">
        <p>
          नेपाली वंशावली परिवारका सदस्यहरूको साझा ठाउँ हो। कृपया सबै आफन्तसँग सम्मानपूर्वक व्यवहार गर्नुहोस्।
        </p>

        <h2 className="text-base font-semibold text-slate-900">के गर्न पाइँदैन</h2>
        <ul className="list-disc space-y-1.5 pl-5">
          <li>गालीगलौज, धम्की, घृणा फैलाउने कुरा वा कसैलाई होच्याउने व्यवहार।</li>
          <li>अश्लील सामग्री, हिंसा, ठगी वा अनावश्यक विज्ञापन।</li>
          <li>अरूको नाममा खाता चलाउनु वा जानीजानी गलत पारिवारिक सम्बन्ध हाल्नु।</li>
          <li>अरू व्यक्तिको अनुमति बिना निजी फोन नम्बर, ठेगाना वा फोटो सार्वजनिक गर्नु।</li>
        </ul>

        <h2 className="text-base font-semibold text-slate-900">बाल सुरक्षा मापदण्ड (शून्य सहनशीलता)</h2>
        <p>
          कुनै पनि रूपमा <strong>बाल यौन शोषण तथा दुर्व्यवहार (CSAE/CSAM)</strong> अक्षम्य छ — अक्षर, तस्बिर, आवाज वा भिडियो जुनसुकै माध्यममा भए पनि। यस्ता सामग्री भेटिने वा उजुरी आउनेबित्तिकै तुरुन्तै हटाइन्छ, खाता रोक्का गरिन्छ र कानुनअनुसार सम्बन्धित निकायमा खबर गरिन्छ।
        </p>

        <h2 className="text-base font-semibold text-slate-900">उजुरी वा रोक्ने तरिका</h2>
        <ul className="list-disc space-y-1.5 pl-5">
          <li><strong>समुदाय पोस्ट र टिप्पणी:</strong> पोस्ट वा टिप्पणीको मेनुमा गएर <em>रिपोर्ट</em> छान्नुहोस्।</li>
          <li><strong>च्याट सन्देश, तस्बिर र आवाज:</strong> सन्देशमा थिचेर <em>उजुरी</em> छान्नुहोस्।</li>
          <li><strong>च्याटमा रोक्न:</strong> निजी कुराकानीको मेनुबाट <em>सन्देश रोक्नुहोस्</em> छान्नुहोस्।</li>
          <li><strong>गलत व्यक्ति जोडिएको भए:</strong> व्यक्तिको पृष्ठमा रहेको झन्डा चिह्न थिचेर जाँचका लागि पठाउनुहोस्।</li>
          <li><strong>कार्यक्रम र कार्यक्रमका तस्बिर:</strong> कार्यक्रम वा तस्बिरको मेनुबाट <em>रिपोर्ट</em> छान्नुहोस्।</li>
        </ul>

        <h2 className="text-base font-semibold text-slate-900">उजुरीको जाँच कसरी हुन्छ</h2>
        <p>
          उजुरीहरू जिम्मेवार समीक्षक र व्यवस्थापकसमक्ष पुग्छन्। उजुरी गर्ने व्यक्तिको नाम अन्य सदस्यबाट गोप्य राखिन्छ। नियम विपरीत सामग्री हटाइन्छ वा खाता रोक्का गरिन्छ। समुदाय पोस्ट हटाइएमा गल्ती भएको लागे अपिल गर्न सकिन्छ।
        </p>

        <h2 className="text-base font-semibold text-slate-900">सुरक्षा सम्पर्क</h2>
        <div className="rounded-xl border border-slate-200 bg-slate-50 p-4">
          <PublicHelpNotice email={helpEmail} lang="ne" />
        </div>
      </section>
    </PublicInfoPage>
  );
}
