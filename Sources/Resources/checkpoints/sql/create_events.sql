CREATE TABLE IF NOT EXISTS events (
    event_type TEXT NOT NULL,
    name TEXT NOT NULL,
    timestamp_ms INTEGER NOT NULL,
    session_id TEXT,
    properties TEXT
);
