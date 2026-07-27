PRAGMA journal_mode=OFF;
CREATE TABLE col (models TEXT NOT NULL);
INSERT INTO col VALUES ('{"1":{"name":"Basic","flds":[{"name":"Front","ord":0},{"name":"Back","ord":1}]}}');
CREATE TABLE notes (mid INTEGER NOT NULL, tags TEXT NOT NULL, flds TEXT NOT NULL);
WITH RECURSIVE counter(value) AS (
    SELECT 1
    UNION ALL
    SELECT value + 1 FROM counter WHERE value < 100001
)
INSERT INTO notes SELECT 1, '', 'Prompt ' || value || char(31) || 'Answer ' || value FROM counter;

