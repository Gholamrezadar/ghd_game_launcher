#include "sqliterepository.h"
#include <QSqlQuery>
#include <QSqlError>
#include <QVariant>
#include <QDateTime>
#include <QTime>
#include <QSet>
#include <QHash>
#include <QDebug>
#include <QJsonArray>
#include <QJsonObject>
#include <QJsonValue>
#include <algorithm>

SQLiteRepository::SQLiteRepository(const QString &dbPath)
{
    // Open the database connection
    m_db = QSqlDatabase::addDatabase("QSQLITE");
    m_db.setDatabaseName(dbPath);

    if (!m_db.open()) {
        qCritical() << "Failed to open SQLite DB:" << m_db.lastError().text();
        return;
    }

    // Ensure tables exist
    initDatabase();

    // Populate default games if DB is empty
    addDefaultGamesIfEmpty();
}

SQLiteRepository::~SQLiteRepository()
{
    if (m_db.isOpen()) {
        m_db.close();
    }
}

void SQLiteRepository::initDatabase()
{
    QSqlQuery query;

    // Table for games
    if (!query.exec(
            R"(CREATE TABLE IF NOT EXISTS games (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT UNIQUE NOT NULL,
            executable_path TEXT NOT NULL,
            poster_url TEXT,
            date_added INTEGER,
            total_playtime_sec INTEGER DEFAULT 0,
            last_played INTEGER
        ))"
            )) {
        qCritical() << "Failed to create games table:" << query.lastError().text();
    }

    // Table for sessions (optional, can extend later)
    if (!query.exec(
            R"(CREATE TABLE IF NOT EXISTS sessions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            game_id INTEGER NOT NULL,
            start_time INTEGER NOT NULL,
            end_time INTEGER,
            duration_sec INTEGER,
            FOREIGN KEY(game_id) REFERENCES games(id)
        ))"
            )) {
        qCritical() << "Failed to create sessions table:" << query.lastError().text();
    }
}

void SQLiteRepository::addDefaultGamesIfEmpty()
{
// moved to main.cpp
}

// Load all games from the database
QVector<Game> SQLiteRepository::loadGames()
{
    QVector<Game> games;
    QSqlQuery query("SELECT name, executable_path, poster_url, date_added, total_playtime_sec, last_played FROM games");

    while (query.next()) {
        Game g;
        g.name = query.value(0).toString();
        g.executablePath = query.value(1).toString();
        g.posterUrl = query.value(2).toString();
        g.dateAdded = QDateTime::fromSecsSinceEpoch(query.value(3).toLongLong());
        g.totalPlaytimeSec = query.value(4).toLongLong();
        g.lastPlayed = QDateTime::fromSecsSinceEpoch(query.value(5).toLongLong());

        games.append(g);
    }

    return games;
}

// Add a new game to the database
void SQLiteRepository::addGame(const Game &game)
{
    QSqlQuery query;
    query.prepare(R"(
        INSERT OR IGNORE INTO games (name, executable_path, poster_url, date_added, total_playtime_sec, last_played)
        VALUES (?, ?, ?, ?, ?, ?)
    )");
    query.addBindValue(game.name);
    query.addBindValue(game.executablePath);
    query.addBindValue(game.posterUrl);
    query.addBindValue(game.dateAdded.toSecsSinceEpoch());
    query.addBindValue(game.totalPlaytimeSec);
    query.addBindValue(game.lastPlayed.isValid() ? game.lastPlayed.toSecsSinceEpoch() : QVariant(QVariant::LongLong));

    if (!query.exec()) {
        qCritical() << "Failed to insert game:" << query.lastError().text();
    }
}

// Remove a game from the database
void SQLiteRepository::removeGame(const QString &gameName) {
    QSqlQuery query;
    query.prepare("DELETE FROM games WHERE name = ?");
    query.addBindValue(gameName);
    
    if (!query.exec()) {
        qCritical() << "Failed to remove game:" << query.lastError().text();
    }
}

// Update an existing game (stats like playtime / lastPlayed)
void SQLiteRepository::updateGame(const Game &game)
{
    QSqlQuery query;
    query.prepare(R"(
        UPDATE games
        SET poster_url = ?, total_playtime_sec = ?, last_played = ?
        WHERE name = ?
    )");
    query.addBindValue(game.posterUrl);
    query.addBindValue(game.totalPlaytimeSec);
    query.addBindValue(game.lastPlayed.isValid() ? game.lastPlayed.toSecsSinceEpoch() : QVariant(QVariant::LongLong));
    query.addBindValue(game.name);

    if (!query.exec()) {
        qCritical() << "Failed to update game:" << query.lastError().text();
    }
}

// Record session start (optional: insert into sessions table)
void SQLiteRepository::recordSessionStart(const QString &gameName)
{
    // Look up game_id
    QSqlQuery query;
    query.prepare("SELECT id FROM games WHERE name = ?");
    query.addBindValue(gameName);
    if (!query.exec() || !query.next()) {
        qCritical() << "Failed to find game for session start:" << gameName;
        return;
    }
    int gameId = query.value(0).toInt();

    qint64 startTime = QDateTime::currentSecsSinceEpoch();
    query.prepare(R"(INSERT INTO sessions (game_id, start_time) VALUES (?, ?))");
    query.addBindValue(gameId);
    query.addBindValue(startTime);

    if (!query.exec()) {
        qCritical() << "Failed to record session start:" << query.lastError().text();
    }
}

// Record session end (update last_played, total_playtime_sec, and sessions table)
void SQLiteRepository::recordSessionEnd(const QString &gameName, qint64 durationSec)
{
    QSqlQuery query;

    // Step 1: Update the games table (total playtime and last played)
    qint64 now = QDateTime::currentSecsSinceEpoch();

    query.prepare(R"(UPDATE games
                     SET last_played = ?, total_playtime_sec = total_playtime_sec + ?
                     WHERE name = ?)");
    query.addBindValue(now);
    query.addBindValue(durationSec);
    query.addBindValue(gameName);

    if (!query.exec()) {
        qCritical() << "Failed to update game stats:" << query.lastError().text();
    }

    // Step 2: Find the last session for this game
    query.prepare(R"(SELECT id FROM sessions
                     WHERE game_id = (SELECT id FROM games WHERE name = ?)
                     ORDER BY start_time DESC
                     LIMIT 1)");
    query.addBindValue(gameName);

    if (!query.exec()) {
        qCritical() << "Failed to find last session for game:" << gameName
                    << query.lastError().text();
        return;
    }

    if (!query.next()) {
        qCritical() << "No session found to update for game:" << gameName;
        return;
    }

    int sessionId = query.value(0).toInt(); // The last session ID

    // Step 3: Update the session with end_time and duration
    query.prepare("UPDATE sessions SET end_time = ?, duration_sec = ? WHERE id = ?");
    query.addBindValue(now);
    query.addBindValue(durationSec);
    query.addBindValue(sessionId);

    if (!query.exec()) {
        qCritical() << "Failed to update session record:" << query.lastError().text();
    }
    else {
        qDebug() << "Session updated successfully for game:" << gameName;
    }
}

int SQLiteRepository::getGameSessionCount(const QString &gameName) const
{
    QSqlQuery query;
    query.prepare(R"(
        SELECT COUNT(*) 
        FROM sessions s
        JOIN games g ON s.game_id = g.id
        WHERE g.name = :name
    )");
    query.bindValue(":name", gameName);

    if (query.exec() && query.next()) {
        return query.value(0).toInt();
    }

    qWarning() << "Failed to get session count:" << query.lastError().text();
    return 0;
}

qint64 SQLiteRepository::getGameMaxSessionDuration(const QString &gameName) const
{
    QSqlQuery query;
    query.prepare(R"(
        SELECT MAX(duration_sec) 
        FROM sessions s
        JOIN games g ON s.game_id = g.id
        WHERE g.name = :name
    )");
    query.bindValue(":name", gameName);

    if (query.exec() && query.next()) {
        return query.value(0).toLongLong();
    }

    qWarning() << "Failed to get max session duration:" << query.lastError().text();
    return 0;
}

QVariantList SQLiteRepository::getPlaytimeChartData(const QString &gameName, int numberOfDays) const
{
    QVariantList result;
    if (numberOfDays <= 0) numberOfDays = 30;  // safeguard
    
    // Resolve game_id
    QSqlQuery gameQuery(m_db);
    gameQuery.prepare("SELECT id FROM games WHERE name = ?");
    gameQuery.addBindValue(gameName);
    if (!gameQuery.exec() || !gameQuery.next()) {
        qWarning() << "Game not found:" << gameName;
        return result;
    }
    int gameId = gameQuery.value(0).toInt();
    
    // Fetch aggregated seconds per day for the requested range
    QSqlQuery query(m_db);
    query.prepare(R"(
        SELECT 
            date(start_time, 'unixepoch', 'localtime') as play_date,
            SUM(duration_sec) as total_seconds
        FROM sessions
        WHERE game_id = ?
          AND start_time >= strftime('%s', 'now', '-' || ? || ' days', 'start of day')
          AND duration_sec IS NOT NULL
        GROUP BY play_date
        ORDER BY play_date ASC
    )");
    query.addBindValue(gameId);
    query.addBindValue(numberOfDays);
    
    if (!query.exec()) {
        qCritical() << "Chart data query failed:" << query.lastError().text();
        return result;
    }
    
    // Map date string → seconds
    QMap<QString, qint64> byDate;
    while (query.next())
        byDate[query.value(0).toString()] = query.value(1).toLongLong();
    
    // Fill all days (including zeros), convert to hours for chart
    QDate today = QDate::currentDate();
    for (int i = numberOfDays - 1; i >= 0; --i) {
        QDate d = today.addDays(-i);
        QDateTime ts(d, QTime(0, 0), Qt::LocalTime);
        
        QVariantMap point;
        point["timestamp"] = ts;
        point["value"] = byDate.value(d.toString("yyyy-MM-dd"), 0) / 3600.0; // hours
        result.append(point);
    }
    return result;
}

QVariantList SQLiteRepository::getPlaytimeChartDataFullHistory(const QString &gameName) const {
    QVariantList result;

    // Resolve game_id
    QSqlQuery gameQuery(m_db);
    gameQuery.prepare("SELECT id FROM games WHERE name = ?");
    gameQuery.addBindValue(gameName);
    if (!gameQuery.exec() || !gameQuery.next()) {
        qWarning() << "Game not found:" << gameName;
        return result;
    }
    int gameId = gameQuery.value(0).toInt();

    // Fetch aggregated seconds per day for all time
    QSqlQuery query(m_db);
    query.prepare(R"(
        SELECT
            date(start_time, 'unixepoch', 'localtime') as play_date,
            SUM(duration_sec) as total_seconds
        FROM sessions
        WHERE game_id = ?
          AND duration_sec IS NOT NULL
        GROUP BY play_date
        ORDER BY play_date ASC
    )");
    query.addBindValue(gameId);

    if (!query.exec()) {
        qCritical() << "Full history chart query failed:" << query.lastError().text();
        return result;
    }

    // Map date string -> seconds
    QMap<QString, qint64> byDate;
    QDate firstDate, lastDate;
    bool hasData = false;

    while (query.next()) {
        QString dateStr = query.value(0).toString();
        byDate[dateStr] = query.value(1).toLongLong();

        QDate d = QDate::fromString(dateStr, "yyyy-MM-dd");
        if (!hasData || d < firstDate)
            firstDate = d;
        if (!hasData || d > lastDate)
            lastDate = d;
        hasData = true;
    }

    if (!hasData)
        return result;

    // Fill every day from first session to today, including zeros
    for (QDate d = firstDate; d <= lastDate; d = d.addDays(1)) {
        QDateTime ts(d, QTime(0, 0), Qt::LocalTime);

        QVariantMap point;
        point["timestamp"] = ts;
        point["value"] = byDate.value(d.toString("yyyy-MM-dd"), 0) / 3600.0;
        result.append(point);
    }

    return result;
}

QVariantList SQLiteRepository::getYearlyPlaytimeHeatmap(int year) const
{
    QVariantList result;

    // Aggregate playtime per day per game for the given year (all games)
    QSqlQuery query(m_db);
    query.prepare(R"(
        SELECT
            date(s.start_time, 'unixepoch', 'localtime') as play_date,
            g.name as game_name,
            g.poster_url,
            MIN(s.start_time) as first_start,
            SUM(s.duration_sec) as total_seconds
        FROM sessions s
        JOIN games g ON g.id = s.game_id
        WHERE s.duration_sec IS NOT NULL
          AND date(s.start_time, 'unixepoch', 'localtime') BETWEEN ? AND ?
        GROUP BY play_date, game_name
        ORDER BY play_date ASC, total_seconds DESC
    )");
    query.addBindValue(QString("%1-01-01").arg(year));
    query.addBindValue(QString("%1-12-31").arg(year));

    if (!query.exec()) {
        qCritical() << "Heatmap query failed:" << query.lastError().text();
        return result;
    }

    // Rows arrive grouped by date; fold them into one entry per day
    QString currentDate;
    QVariantList currentGames;
    qint64 currentTotalSec = 0;

    while (query.next()) {
        QString dateStr = query.value(0).toString();

        if (!currentDate.isEmpty() && dateStr != currentDate) {
            QDate d = QDate::fromString(currentDate, "yyyy-MM-dd");
            QVariantMap day;
            day["timestamp"] = QDateTime(d, QTime(0, 0), Qt::LocalTime);
            day["totalHours"] = currentTotalSec / 3600.0;
            day["games"] = currentGames;
            result.append(day);

            currentGames = QVariantList();
            currentTotalSec = 0;
        }

        currentDate = dateStr;

        QVariantMap gameEntry;
        gameEntry["name"] = query.value(1).toString();
        gameEntry["posterUrl"] = query.value(2).toString();
        gameEntry["firstStartSec"] = query.value(3).toLongLong();
        gameEntry["hours"] = query.value(4).toLongLong() / 3600.0;
        currentGames.append(gameEntry);
        currentTotalSec += query.value(4).toLongLong();
    }

    // Flush the last day
    if (!currentDate.isEmpty()) {
        QDate d = QDate::fromString(currentDate, "yyyy-MM-dd");
        QVariantMap day;
        day["timestamp"] = QDateTime(d, QTime(0, 0), Qt::LocalTime);
        day["totalHours"] = currentTotalSec / 3600.0;
        day["games"] = currentGames;
        result.append(day);
    }

    return result;
}

QVariantList SQLiteRepository::getHeatmapYears() const
{
    QVariantList years;

    QSqlQuery query(m_db);
    query.prepare(R"(
        SELECT DISTINCT strftime('%Y', date(start_time, 'unixepoch', 'localtime'))
        FROM sessions
        WHERE duration_sec IS NOT NULL
        ORDER BY 1
    )");

    if (!query.exec()) {
        qCritical() << "Heatmap years query failed:" << query.lastError().text();
        return years;
    }

    while (query.next())
        years.append(query.value(0).toInt());

    // Always offer the current year, even if it has no sessions yet
    int currentYear = QDate::currentDate().year();
    if (!years.contains(currentYear))
        years.append(currentYear);

    std::sort(years.begin(), years.end(), [](const QVariant &a, const QVariant &b) {
        return a.toInt() < b.toInt();
    });
    return years;
}

QVariantList SQLiteRepository::getHourlyPlayDistribution(int year) const
{
    // Seed all 24 hours so the chart always has a full set of buckets
    QVariantList buckets;
    for (int hour = 0; hour < 24; ++hour) {
        QVariantMap bucket;
        bucket["hour"] = hour;
        bucket["count"] = 0;
        buckets.append(bucket);
    }

    // Fetch every session that started in the year. A session counts towards
    // every hour of the day it overlaps, not just the hour it started in.
    QSqlQuery query(m_db);
    query.prepare(R"(
        SELECT start_time, duration_sec
        FROM sessions
        WHERE duration_sec IS NOT NULL
          AND strftime('%Y', start_time, 'unixepoch', 'localtime') = ?
    )");
    query.addBindValue(QString::number(year));

    if (!query.exec()) {
        qCritical() << "Hourly play distribution query failed:" << query.lastError().text();
        return buckets;
    }

    while (query.next()) {
        qint64 startSec = query.value(0).toLongLong();
        qint64 durationSec = query.value(1).toLongLong();
        if (durationSec <= 0)
            continue;

        QDateTime start = QDateTime::fromSecsSinceEpoch(startSec, Qt::LocalTime);
        QDateTime end = start.addSecs(durationSec);

        // Walk hour boundaries so multi-hour (and multi-day) sessions are
        // counted once in each distinct hour-of-day they intersect.
        QDateTime cursor(start.date(), QTime(start.time().hour(), 0), Qt::LocalTime);
        QSet<int> hours;
        while (cursor < end) {
            hours.insert(cursor.time().hour());
            cursor = cursor.addSecs(3600);
        }

        for (int hour : hours) {
            QVariantMap bucket = buckets[hour].toMap();
            bucket["count"] = bucket.value("count").toInt() + 1;
            buckets[hour] = bucket;
        }
    }

    return buckets;
}

QVariantList SQLiteRepository::getSessions(const QString &gameName) const {
    QVariantList sessions;

    // Resolve game_id
    QSqlQuery gameQuery(m_db);
    gameQuery.prepare("SELECT id FROM games WHERE name = ?");
    gameQuery.addBindValue(gameName);

    if (!gameQuery.exec() || !gameQuery.next()) {
        qWarning() << "Game not found for getSessions:" << gameName;
        return sessions;
    }

    int gameId = gameQuery.value(0).toInt();

    // Fetch all sessions for this game, ordered by start time (newest first)
    QSqlQuery query(m_db);
    query.prepare(R"(
        SELECT id, start_time, end_time, duration_sec
        FROM sessions
        WHERE game_id = ?
        ORDER BY start_time DESC
    )");
    query.addBindValue(gameId);

    if (!query.exec()) {
        qCritical() << "Failed to get sessions for game:" << gameName << query.lastError().text();
        return sessions;
    }

    while (query.next()) {
        QVariantMap session;

        int sessionId = query.value(0).toInt();
        qint64 startTimeSec = query.value(1).toLongLong();
        qint64 endTimeSec = query.value(2).toLongLong();
        qint64 durationSec = query.value(3).toLongLong();

        // Convert timestamps to QDateTime for easier use in QML/UI
        QDateTime startDateTime = QDateTime::fromSecsSinceEpoch(startTimeSec, Qt::LocalTime);
        QDateTime endDateTime = endTimeSec > 0 ? QDateTime::fromSecsSinceEpoch(endTimeSec, Qt::LocalTime) : QDateTime();

        session["id"] = sessionId;
        session["gameName"] = gameName;
        session["startTime"] = startDateTime;
        session["startTimeSec"] = startTimeSec;
        session["endTime"] = endDateTime;
        session["endTimeSec"] = endTimeSec;
        session["durationSec"] = durationSec;
        session["durationHours"] = durationSec / 3600.0;
        session["durationMinutes"] = durationSec / 60.0;

        // Format duration as human-readable string (HH:MM:SS)
        int hours = durationSec / 3600;
        int minutes = (durationSec % 3600) / 60;
        int seconds = durationSec % 60;
        session["durationFormatted"] = QString("%1:%2:%3").arg(hours, 2, 10, QChar('0')).arg(minutes, 2, 10, QChar('0')).arg(seconds, 2, 10, QChar('0'));

        // Check if session is ongoing (no end time)
        session["isOngoing"] = (endTimeSec == 0);

        sessions.append(session);
    }

    qDebug() << "Retrieved" << sessions.size() << "sessions for game:" << gameName;
    for (auto sess : sessions) {
        qDebug() << sess.toMap()["id"];
        qDebug() << sess.toMap()["gameName"];
        qDebug() << sess.toMap()["startTime"];
        qDebug() << sess.toMap()["durationSec"];
    }
    qDebug() << "Retrieved" << sessions.size() << "sessions for game:" << gameName;

    return sessions;
}

// Convert a DB integer column to JSON, preserving NULL as JSON null.
static QJsonValue dbToJson(const QVariant &v)
{
    if (!v.isValid() || v.isNull())
        return QJsonValue(QJsonValue::Null);
    return QJsonValue(v.toLongLong());
}

// Convert a JSON value back to a DB bind value, preserving null.
static QVariant jsonToDb(const QJsonValue &v)
{
    if (v.isNull() || v.isUndefined())
        return QVariant();
    return QVariant(v.toVariant().toLongLong());
}

QJsonObject SQLiteRepository::exportData() const
{
    QJsonObject root;

    QJsonArray games;
    QSqlQuery gameQuery(m_db);
    if (gameQuery.exec(R"(SELECT name, executable_path, poster_url, date_added, total_playtime_sec, last_played
                          FROM games ORDER BY name)")) {
        while (gameQuery.next()) {
            QJsonObject o;
            o["name"] = gameQuery.value(0).toString();
            o["executable_path"] = gameQuery.value(1).toString();
            o["poster_url"] = gameQuery.value(2).toString();
            o["date_added"] = dbToJson(gameQuery.value(3));
            o["total_playtime_sec"] = gameQuery.value(4).toLongLong();
            o["last_played"] = dbToJson(gameQuery.value(5));
            games.append(o);
        }
    } else {
        qCritical() << "Export games query failed:" << gameQuery.lastError().text();
    }
    root["games"] = games;

    QJsonArray sessions;
    QSqlQuery sessionQuery(m_db);
    if (sessionQuery.exec(R"(SELECT g.name, s.start_time, s.end_time, s.duration_sec
                             FROM sessions s JOIN games g ON g.id = s.game_id
                             ORDER BY g.name, s.start_time, s.id)")) {
        while (sessionQuery.next()) {
            QJsonObject o;
            o["game"] = sessionQuery.value(0).toString();
            o["start_time"] = sessionQuery.value(1).toLongLong();
            o["end_time"] = dbToJson(sessionQuery.value(2));
            o["duration_sec"] = dbToJson(sessionQuery.value(3));
            sessions.append(o);
        }
    } else {
        qCritical() << "Export sessions query failed:" << sessionQuery.lastError().text();
    }
    root["sessions"] = sessions;

    return root;
}

void SQLiteRepository::importData(const QJsonObject &data)
{
    if (!m_db.transaction())
        qCritical() << "Import: failed to start transaction:" << m_db.lastError().text();

    // Existing game name -> id (used to detect overwrites).
    QHash<QString, int> idByName;
    QSqlQuery existing(m_db);
    if (existing.exec("SELECT id, name FROM games")) {
        while (existing.next())
            idByName.insert(existing.value(1).toString(), existing.value(0).toInt());
    }

    for (const QJsonValue &v : data.value("games").toArray()) {
        const QJsonObject o = v.toObject();
        const QString name = o.value("name").toString();
        if (name.isEmpty())
            continue;

        const QString exe = o.value("executable_path").toString();
        const QString poster = o.value("poster_url").toString();
        const QVariant dateAdded = jsonToDb(o.value("date_added"));
        const qint64 playtime = o.value("total_playtime_sec").toVariant().toLongLong();
        const QVariant lastPlayed = jsonToDb(o.value("last_played"));

        if (idByName.contains(name)) {
            const int id = idByName.value(name);

            QSqlQuery update;
            update.prepare("UPDATE games SET executable_path = ?, poster_url = ?, date_added = ?, "
                           "total_playtime_sec = ?, last_played = ? WHERE id = ?");
            update.addBindValue(exe);
            update.addBindValue(poster);
            update.addBindValue(dateAdded);
            update.addBindValue(playtime);
            update.addBindValue(lastPlayed);
            update.addBindValue(id);
            if (!update.exec())
                qCritical() << "Import: failed to overwrite game" << name << update.lastError().text();

            // Overwrite means the imported sessions replace any existing ones.
            QSqlQuery del;
            del.prepare("DELETE FROM sessions WHERE game_id = ?");
            del.addBindValue(id);
            if (!del.exec())
                qCritical() << "Import: failed to clear sessions for" << name << del.lastError().text();
        } else {
            QSqlQuery insert;
            insert.prepare("INSERT INTO games (name, executable_path, poster_url, date_added, "
                           "total_playtime_sec, last_played) VALUES (?, ?, ?, ?, ?, ?)");
            insert.addBindValue(name);
            insert.addBindValue(exe);
            insert.addBindValue(poster);
            insert.addBindValue(dateAdded);
            insert.addBindValue(playtime);
            insert.addBindValue(lastPlayed);
            if (!insert.exec()) {
                qCritical() << "Import: failed to insert game" << name << insert.lastError().text();
                continue;
            }
            idByName.insert(name, insert.lastInsertId().toInt());
        }
    }

    for (const QJsonValue &v : data.value("sessions").toArray()) {
        const QJsonObject o = v.toObject();
        const QString name = o.value("game").toString();
        if (!idByName.contains(name))
            continue;

        QSqlQuery insert;
        insert.prepare("INSERT INTO sessions (game_id, start_time, end_time, duration_sec) "
                       "VALUES (?, ?, ?, ?)");
        insert.addBindValue(idByName.value(name));
        insert.addBindValue(o.value("start_time").toVariant().toLongLong());
        insert.addBindValue(jsonToDb(o.value("end_time")));
        insert.addBindValue(jsonToDb(o.value("duration_sec")));
        if (!insert.exec())
            qCritical() << "Import: failed to insert session for" << name << insert.lastError().text();
    }

    if (!m_db.commit())
        qCritical() << "Import: failed to commit:" << m_db.lastError().text();
}
