import type { Metadata } from 'next';
import {
  PublicHelpNotice,
  PublicInfoPage,
  readPublicHelpEmail,
} from '../../components/PublicInfoPage';

export const dynamic = 'force-dynamic';

export const metadata: Metadata = {
  title: 'Delete your account · Nepali Bansawali',
  robots: { index: false, follow: false },
};

export default function DeleteAccountPage() {
  const helpEmail = readPublicHelpEmail();

  return (
    <PublicInfoPage
      titleEn="Delete your account"
      titleNe="तपाईंको खाता हटाउने"
      current="delete-account"
    >
      <section id="english" lang="en" className="space-y-5 text-sm leading-6 text-slate-800">
        <h2 className="text-lg font-semibold text-slate-900">How to delete inside the app</h2>
        <ol className="list-decimal space-y-1.5 pl-5">
          <li>Open Nepali Bansawali and sign in.</li>
          <li>Go to your Profile and open <strong>Settings</strong>.</li>
          <li>Tap <strong>Delete my account</strong>.</li>
          <li>Tap <strong>Send me a code</strong>, enter the 6-digit code sent to you, tick the confirmation box, and tap <strong>Request account deletion</strong>.</li>
        </ol>
        <p>
          Right after you confirm, you are signed out on every device and reminders stop. Your account waits <strong>30 days</strong> before deletion finishes. Signing in again within those 30 days cancels the request.
        </p>

        <h3 className="text-base font-semibold text-slate-900">What is deleted after 30 days</h3>
        <ul className="list-disc space-y-1.5 pl-5">
          <li>Your sign-in email or phone identity, active sessions, saved devices, notification preferences, roles, and your block list.</li>
          <li>Any approximate household map location you shared (coordinates cleared and marked withdrawn).</li>
          <li>Your pseudonymous usage counts, if any were recorded.</li>
          <li>Photos and files you uploaded, except evidence attached to a disputed claim.</li>
          <li>The text of your chat messages is cleared and you leave every conversation. A full chat row is deleted only after every participant deletes it, or 90 days after a group closes, and not while held for a report or legal hold.</li>
        </ul>

        <h3 className="text-base font-semibold text-slate-900">What stays, and for how long</h3>
        <ul className="list-disc space-y-1.5 pl-5">
          <li><strong>Family tree record:</strong> Your place and name in the tree stay, unlinked from your account, so your relatives do not lose their family record.</li>
          <li><strong>Community posts and comments:</strong> Marked removed right away. Removed items with no replies or reports are deleted after <strong>180 days</strong>; items linked to a report, appeal, escalation, or moderation decision are held for up to <strong>2 years</strong>.</li>
          <li><strong>Closed requests and reports:</strong> Personal details on closed claims, change requests, and link requests are cleared after <strong>2 years</strong>. Links to your account on resolved reports are cleared after <strong>2 years</strong>.</li>
          <li><strong>Disputed-claim evidence:</strong> Any upload attached to a disputed claim is placed on legal hold for <strong>3 years (1,095 days)</strong> or until the dispute is resolved.</li>
          <li><strong>Security audit records:</strong> Non-content audit records and a minimal account tombstone (with personal fields cleared) stay for integrity and foreign-key records.</li>
        </ul>

        <h3 className="text-base font-semibold text-slate-900">Ask to delete without the app</h3>
        <p>
          If you cannot open the app (for example, after uninstalling it or losing access to your phone), contact us using the help email below from the email or phone number connected to your account. Because no automatic web form deletes accounts yet, a verified administrator will guide you through removing the account.
        </p>
        <div className="rounded-xl border border-slate-200 bg-slate-50 p-4">
          <PublicHelpNotice email={helpEmail} lang="en" />
        </div>
      </section>

      <hr className="border-slate-200" />

      <section id="nepali" lang="ne" className="space-y-5 text-sm leading-7 text-slate-800">
        <h2 className="text-lg font-semibold text-slate-900">एपभित्रबाट खाता कसरी हटाउने</h2>
        <ol className="list-decimal space-y-1.5 pl-5">
          <li>नेपाली वंशावली एप खोलेर साइन इन गर्नुहोस्।</li>
          <li>आफ्नो प्रोफाइलमा गएर <strong>सेटिङ</strong> खोल्नुहोस्।</li>
          <li><strong>मेरो खाता हटाउनुहोस्</strong> मा थिच्नुहोस्।</li>
          <li><strong>कोड पठाउनुहोस्</strong> मा थिच्नुहोस्, आएको ६ अङ्कको कोड हाल्नुहोस्, पुष्टि बाकसमा चिह्न लगाउनुहोस् र <strong>खाता हटाउन अनुरोध गर्नुहोस्</strong> मा थिच्नुहोस्।</li>
        </ol>
        <p>
          पुष्टि गर्नेबित्तिकै तपाईं सबै फोनबाट साइन आउट हुनुहुनेछ र सूचनाहरू रोकिनेछन्। खाता पूरा हटाउन <strong>३० दिन</strong> पर्खिइन्छ। ती ३० दिनभित्र फेरि साइन इन गरेमा अनुरोध रद्द हुन्छ।
        </p>

        <h3 className="text-base font-semibold text-slate-900">३० दिनपछि हट्ने विवरण</h3>
        <ul className="list-disc space-y-1.5 pl-5">
          <li>साइन-इन इमेल वा फोन, सक्रिय सत्र, यन्त्र, सूचना छनौट, भूमिका र तपाईंले रोकेका व्यक्तिको सूची।</li>
          <li>नक्सामा राखेको ठेगाना (निर्देशाङ्क मेटिन्छ र हटाइएको चिह्न लाग्छ)।</li>
          <li>यदि रेकर्ड गरिएको छ भने तपाईंको प्रयोग तथ्याङ्क।</li>
          <li>तपाईंले पठाएका तस्बिर र फाइलहरू (विवादमा परेको दावीको प्रमाण बाहेक)।</li>
          <li>तपाईंले पठाएका च्याट सन्देशका अक्षरहरू मेटिन्छन् र तपाईं सबै समूहबाट निस्किनुहुन्छ। पूरा कुराकानी सबै सदस्यले मेटाएपछि वा समूह बन्द भएको ९० दिनपछि मात्र हट्छ (उजुरी वा कानुनी रोक्का भएमा पर्खिन्छ)।</li>
        </ul>

        <h3 className="text-base font-semibold text-slate-900">के रहन्छ र कति समयसम्म</h3>
        <ul className="list-disc space-y-1.5 pl-5">
          <li><strong>वंशवृक्ष अभिलेख:</strong> तपाईंको नाम र स्थान वंशवृक्षमा रहन्छ (तपाईंको खाताबाट छुट्टिन्छ), ताकि आफन्तले नगुमाऊन्।</li>
          <li><strong>समुदाय पोस्ट र टिप्पणी:</strong> तुरुन्तै हटाइएका देखिन्छन्। जवाफ वा उजुरी नभएका १८० दिनपछि हट्छन्; उजुरी, अपिल वा समीक्षासँग जोडिएका <strong>२ वर्ष</strong> सम्म राखिन्छन्।</li>
          <li><strong>बन्द भएका अनुरोध र उजुरी:</strong> बन्द दावी, परिवर्तन र जोडिने अनुरोधका व्यक्तिगत विवरण <strong>२ वर्ष</strong> पछि मेटिन्छन्; समाधान भएका उजुरीमा तपाईंको खाताको जोडाइ पनि <strong>२ वर्ष</strong> पछि हट्छ।</li>
          <li><strong>विवादित दावीको प्रमाण:</strong> विवादमा परेको दावीको प्रमाण <strong>३ वर्ष (१,०९५ दिन)</strong> सम्म वा विवाद टुङ्गिएसम्म राखिन्छ।</li>
          <li><strong>सुरक्षा अडिट अभिलेख:</strong> सामग्रीरहित अडिट अभिलेख र व्यक्तिगत विवरण हटाइएको खाली खाता चिह्न प्रणालीको सुरक्षाका लागि रहन्छ।</li>
        </ul>

        <h3 className="text-base font-semibold text-slate-900">एप बिना खाता हटाउन अनुरोध</h3>
        <p>
          तपाईं एप खोल्न सक्नुहुन्न भने (जस्तै एप हटाउनुभयो वा फोन हरायो), तलको सहायता इमेलमा लेख्नुहोस्। अहिले स्वतः खाता हटाउने वेब फारम नभएकाले जिम्मेवार व्यवस्थापकले तपाईंको अनुरोधमा मद्दत गर्नुहुनेछ।
        </p>
        <div className="rounded-xl border border-slate-200 bg-slate-50 p-4">
          <PublicHelpNotice email={helpEmail} lang="ne" />
        </div>
      </section>
    </PublicInfoPage>
  );
}
