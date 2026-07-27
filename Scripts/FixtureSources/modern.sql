PRAGMA journal_mode=OFF;
CREATE TABLE notetypes (id INTEGER PRIMARY KEY, name TEXT NOT NULL);
CREATE TABLE fields (ntid INTEGER NOT NULL, ord INTEGER NOT NULL, name TEXT NOT NULL);
CREATE TABLE notes (mid INTEGER NOT NULL, tags TEXT NOT NULL, flds TEXT NOT NULL);
INSERT INTO notetypes VALUES (2000, 'Japanese');
INSERT INTO notetypes VALUES (3000, 'Science');
INSERT INTO fields VALUES (2000, 0, 'Expression');
INSERT INTO fields VALUES (2000, 1, 'Reading');
INSERT INTO fields VALUES (2000, 2, 'Meaning');
INSERT INTO fields VALUES (3000, 0, 'Question');
INSERT INTO fields VALUES (3000, 1, 'Answer');
INSERT INTO notes VALUES (2000, 'fixture modern', '<ruby>学校<rt>がっこう</rt></ruby>' || char(31) || 'ガッコウ' || char(31) || 'school');
INSERT INTO notes VALUES (3000, 'fixture mixed', 'Powerhouse of the cell' || char(31) || 'mitochondria');
INSERT INTO notes VALUES (2000, 'fixture media', '<img src="sun.png">日' || char(31) || 'ひ[sound:sun.mp3]' || char(31) || 'sun');

