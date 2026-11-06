#!/bin/bash

# Script to create the JMdict SQLite database
# This should be run during the build process or manually to create jmdict.db

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
DB_FILE="$SCRIPT_DIR/jmdict.db"
SQL_FILE="$SCRIPT_DIR/create_jmdict_db.sql"

# Remove existing database if it exists
if [ -f "$DB_FILE" ]; then
    echo "Removing existing database..."
    rm "$DB_FILE"
fi

# Create new database
echo "Creating JMdict database..."
sqlite3 "$DB_FILE" < "$SQL_FILE"

if [ $? -eq 0 ]; then
    echo "Database created successfully at: $DB_FILE"
    echo "Database size: $(du -h "$DB_FILE" | cut -f1)"
else
    echo "Error creating database"
    exit 1
fi

# Verify database
echo "Verifying database..."
ENTRY_COUNT=$(sqlite3 "$DB_FILE" "SELECT COUNT(*) FROM entries;")
echo "Total entries: $ENTRY_COUNT"

echo "Done!"
