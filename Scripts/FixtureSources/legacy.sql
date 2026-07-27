PRAGMA journal_mode=OFF;
CREATE TABLE col (models TEXT NOT NULL);
INSERT INTO col VALUES ('{"1000":{"name":"Basic","flds":[{"name":"Front","ord":0},{"name":"Back","ord":1},{"name":"Definition","ord":2}]}}');
CREATE TABLE notes (mid INTEGER NOT NULL, tags TEXT NOT NULL, flds TEXT NOT NULL);
INSERT INTO notes VALUES (1000, 'fixture legacy', '<b>山</b>' || char(31) || 'やま;サン' || char(31) || 'mountain');
INSERT INTO notes VALUES (1000, 'fixture media', '<img src="river.png">川' || char(31) || 'かわ[sound:river.mp3]' || char(31) || 'river');

