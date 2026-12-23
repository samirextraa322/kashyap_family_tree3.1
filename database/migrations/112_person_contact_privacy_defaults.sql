-- New Persons share phone and address with immediate family unless someone chooses wider. Existing choices are untouched.
ALTER TABLE persons
  ALTER COLUMN phone_visibility SET DEFAULT 'IMMEDIATE_FAMILY',
  ALTER COLUMN address_visibility SET DEFAULT 'IMMEDIATE_FAMILY';
