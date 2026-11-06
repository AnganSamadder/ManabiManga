-- JMdict SQLite Database Schema
-- This schema is designed for fast Japanese dictionary lookups

-- Main entries table
CREATE TABLE IF NOT EXISTS entries (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    kanji TEXT NOT NULL,
    reading TEXT NOT NULL,
    glosses TEXT NOT NULL,  -- JSON array: ["meaning1", "meaning2"]
    pos TEXT NOT NULL        -- JSON array: ["noun", "verb"]
);

-- Indexes for fast lookups
CREATE INDEX IF NOT EXISTS idx_kanji ON entries(kanji);
CREATE INDEX IF NOT EXISTS idx_reading ON entries(reading);

-- Full-Text Search virtual table for fuzzy matching
CREATE VIRTUAL TABLE IF NOT EXISTS entries_fts USING fts5(
    kanji, 
    reading
);

-- Sample data for testing (can be removed in production)
INSERT INTO entries (kanji, reading, glosses, pos) VALUES
    ('本', 'ほん', '["book", "main", "origin"]', '["noun", "prefix"]'),
    ('読む', 'よむ', '["to read"]', '["verb"]'),
    ('漫画', 'まんが', '["manga", "comic"]', '["noun"]'),
    ('日本語', 'にほんご', '["Japanese language"]', '["noun"]'),
    ('勉強', 'べんきょう', '["study", "learning"]', '["noun", "verb"]'),
    ('学生', 'がくせい', '["student"]', '["noun"]'),
    ('先生', 'せんせい', '["teacher", "master"]', '["noun"]'),
    ('食べる', 'たべる', '["to eat"]', '["verb"]'),
    ('飲む', 'のむ', '["to drink"]', '["verb"]'),
    ('見る', 'みる', '["to see", "to watch"]', '["verb"]'),
    ('聞く', 'きく', '["to hear", "to listen", "to ask"]', '["verb"]'),
    ('話す', 'はなす', '["to speak", "to talk"]', '["verb"]'),
    ('書く', 'かく', '["to write"]', '["verb"]'),
    ('行く', 'いく', '["to go"]', '["verb"]'),
    ('来る', 'くる', '["to come"]', '["verb"]'),
    ('する', 'する', '["to do"]', '["verb"]'),
    ('ある', 'ある', '["to exist (inanimate)", "to have"]', '["verb"]'),
    ('いる', 'いる', '["to exist (animate)", "to be"]', '["verb"]'),
    ('大きい', 'おおきい', '["big", "large"]', '["adjective"]'),
    ('小さい', 'ちいさい', '["small", "little"]', '["adjective"]'),
    ('新しい', 'あたらしい', '["new"]', '["adjective"]'),
    ('古い', 'ふるい', '["old"]', '["adjective"]'),
    ('良い', 'よい', '["good"]', '["adjective"]'),
    ('悪い', 'わるい', '["bad"]', '["adjective"]'),
    ('高い', 'たかい', '["high", "tall", "expensive"]', '["adjective"]'),
    ('安い', 'やすい', '["cheap", "inexpensive"]', '["adjective"]');

-- Populate FTS table with existing entries
INSERT INTO entries_fts (rowid, kanji, reading)
SELECT id, kanji, reading FROM entries;
