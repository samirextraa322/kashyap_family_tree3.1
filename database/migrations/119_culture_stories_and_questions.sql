-- CULTURE-1: one writer and one different checker, a picture per story, "told by", and weekly questions.
-- Owner's decision 24 Dec 2026. Old revisions, events and published stories are kept as they are.

-- 041 required a separate reviewer before approval. One checker is now enough. The writer is still
-- barred by 041's own check (approved_by <> author_id), which stays.
DO $$ DECLARE c record; BEGIN
 FOR c IN SELECT conname FROM pg_constraint WHERE conrelid='cultural_revisions'::regclass AND contype='c'
   AND pg_get_constraintdef(oid) LIKE '%reviewer_id IS NOT NULL%' LOOP
  EXECUTE format('ALTER TABLE cultural_revisions DROP CONSTRAINT %I', c.conname);
 END LOOP;
END $$;
ALTER TABLE cultural_revisions ADD CONSTRAINT cultural_revisions_checked_check
 CHECK(state NOT IN ('APPROVED','PUBLISHED','SUPERSEDED') OR (approved_by IS NOT NULL AND approved_at IS NOT NULL));

-- Uploaded story pictures. Only an asset listed here can be attached to a story.
CREATE TABLE cultural_pictures (
 asset_id UUID PRIMARY KEY REFERENCES media_assets(id),
 document_id UUID REFERENCES cultural_documents(id),
 client_upload_id UUID NOT NULL,
 uploaded_by UUID NOT NULL REFERENCES user_accounts(id),
 created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
 UNIQUE(uploaded_by, client_upload_id)
);

ALTER TABLE cultural_revisions
 ADD COLUMN told_by VARCHAR(200),
 ADD COLUMN relied_on TEXT,
 ADD COLUMN picture_asset_id UUID REFERENCES cultural_pictures(asset_id),
 ADD COLUMN picture_description VARCHAR(300),
 ADD COLUMN picture_credit VARCHAR(300),
 ADD CONSTRAINT cultural_revisions_picture_check CHECK(picture_asset_id IS NULL
   OR (picture_description IS NOT NULL AND picture_credit IS NOT NULL));

CREATE TABLE cultural_weekly_questions (
 id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
 text_nepali VARCHAR(300) NOT NULL,
 text_english VARCHAR(300),
 sort_order INT NOT NULL,
 is_active BOOLEAN NOT NULL DEFAULT TRUE,
 updated_by UUID REFERENCES user_accounts(id),
 created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
 updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO cultural_weekly_questions(sort_order, text_nepali, text_english) VALUES
 (1,  'तपाईं सानो हुँदा कुन खेल सबैभन्दा मन पर्थ्यो?', 'Which game did you like best when you were small?'),
 (2,  'तपाईं कुन विद्यालयमा पढ्नुभयो, र त्यहाँ कसरी पुग्नुहुन्थ्यो?', 'Where did you go to school, and how did you get there?'),
 (3,  'तपाईंलाई सम्झना भएको पहिलो घर कस्तो थियो?', 'What was the first house you remember like?'),
 (4,  'सानो हुँदा तपाईंलाई कुन खाना सबैभन्दा मीठो लाग्थ्यो?', 'Which food did you love most as a child?'),
 (5,  'तपाईंको पहिलो लामो यात्रा कहाँको थियो?', 'Where did your first long journey take you?'),
 (6,  'तपाईंले गरेको पहिलो काम के थियो?', 'What was the first work you ever did?'),
 (7,  'बाल्यकालको कुन कुरा सम्झँदा तपाईंलाई अझै हाँसो आउँछ?', 'What from your childhood still makes you smile?'),
 (8,  'विद्यालयका कुन शिक्षक वा साथी तपाईंलाई अझै याद आउँछ?', 'Which teacher or school friend do you still remember?'),
 (9,  'त्यो पहिलो घरको वरिपरि के के थियो?', 'What was around your first house?'),
 (10, 'तपाईंले सबैभन्दा पहिले कुन खानेकुरा पकाउन सिक्नुभयो?', 'What was the first food you learned to cook?'),
 (11, 'पहिले एक ठाउँबाट अर्को ठाउँ कसरी जानुहुन्थ्यो?', 'How did you travel from place to place in those days?'),
 (12, 'आफ्नो कुन सीप वा कामले तपाईंलाई खुसी दिन्छ?', 'Which skill or work of yours makes you happy?');
