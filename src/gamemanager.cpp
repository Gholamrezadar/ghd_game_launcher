#include "gamemanager.h"

#include <QDebug>
#include <QVariantMap>
#include <QFileInfo>
#include <QFile>
#include <QDir>
#include <QStandardPaths>
#include <QJsonDocument>
#include <QJsonObject>
#include <QUrl>
#include <random>

// Accept either a plain filesystem path or a file:/// URL (as returned by
// QML's FileDialog.selectedFile) and turn it into a local path.
static QString resolvedFilePath(const QString &raw)
{
    if (raw.startsWith("file:", Qt::CaseInsensitive))
        return QUrl(raw).toLocalFile();
    return raw;
}

// Executables are stored as file:/// URLs (or plain paths); strip the scheme
// and decode any percent-encoding so QFileInfo sees a real filesystem path.
static QString resolveExecutablePath(const QString &raw)
{
    QString path = raw.trimmed();
    if (path.startsWith("file:///", Qt::CaseInsensitive))
        path = path.mid(8);
    else if (path.startsWith("file://", Qt::CaseInsensitive))
        path = path.mid(7);
    return QUrl::fromPercentEncoding(path.toUtf8());
}

GameManager::GameManager(GameRepository *repository, QObject *parent)
    : QObject(parent),
    m_repository(repository)
{
    // Make the connections
    connect(this, &GameManager::gamesChanged,
            this, &GameManager::rebuildDisplayGames);

    connect(this, &GameManager::sortModeChanged,
            this, &GameManager::rebuildDisplayGames);

    connect(this, &GameManager::ascendingChanged,
            this, &GameManager::rebuildDisplayGames);

    connect(this, &GameManager::filterTextChanged,
            this, &GameManager::rebuildDisplayGames);

    // Load games from the repository (SQLite or any other backend)
    m_games = m_repository->loadGames();

    // Cache installed state once at startup (avoids per-delegate disk I/O).
    refreshInstalledCache();

    // Debug: report any games whose executable no longer exists on disk.
    qDebug() << "[installed] Checking" << m_games.size() << "game(s) for missing executables";
    for (const Game &g : m_games) {
        if (!isGameInstalled(g.name))
            qDebug() << "[installed] MISSING:" << g.name << "->" << g.executablePath;
    }

    // Notify the ui that games are available
    emit gamesChanged();
}

/*
    Expose structured info about games to QML.
    QVariantMap maps cleanly to JS objects.
*/
QVariantList GameManager::games() const
{
    // qDebug() << "-- GameManager::games() called";
    QVariantList list;

    for (const auto &g : m_games)
    {
        QVariantMap m;
        m["name"] = g.name;
        m["posterUrl"] = g.posterUrl;
        m["dateAdded"] = g.dateAdded;
        m["executablePath"] = g.executablePath;
        m["dateAdded"] = g.dateAdded.toString("yyyy-MM-dd HH:mm");
        m["lastPlayed"] = g.lastPlayed.isValid()
                              ? g.lastPlayed.toString("yyyy-MM-dd HH:mm")
                              : "Never";
        m["playtimeMin"] = g.totalPlaytimeSec / 60;
        m["totalPlaytimeSec"] = g.totalPlaytimeSec;
        list << m;
    }

    return list;
}

QVariantList GameManager::displayGames() const
{
    QVariantList list;

    for (const auto &g : m_displayGames)
    {
        QVariantMap m;
        m["name"] = g.name;
        m["posterUrl"] = g.posterUrl;
        m["dateAdded"] = g.dateAdded;
        m["executablePath"] = g.executablePath;
        m["dateAdded"] = g.dateAdded.toString("yyyy-MM-dd HH:mm");
        m["lastPlayed"] = g.lastPlayed.isValid()
                              ? g.lastPlayed.toString("yyyy-MM-dd HH:mm")
                              : "Never";
        m["playtimeMin"] = g.totalPlaytimeSec / 60;
        m["totalPlaytimeSec"] = g.totalPlaytimeSec;
        list << m;
    }

    return list;

}

QString GameManager::currentGame() const {
    return m_currentGame;
}

QVariantList GameManager::currentGameSessions() const {
    return m_currentGameSessions;
}

int GameManager::sortMode() const {
    return m_sortIndex;
}

// Launch a game given index
void GameManager::launchGame(const QString &name)
{
    int index = -1;
    for(int i=0; i<m_games.length(); i++)
    {
        if(m_games[i].name == name) {
            index = i;
            break;
        }
    }

    if (index == -1) {
        qWarning() << "Game " << name << "Doesn't Exist!";

    }

    Game &game = m_games[index];

    // Remove file:/// if it exists
    QString fixedExePath = game.executablePath;
    if (fixedExePath.startsWith("file:///"))
        fixedExePath = fixedExePath.mid(8);

    auto *session = new GameSession(
        index,
        game.name,
        fixedExePath,
        this);

    // Record session start in DB immediately
    m_repository->recordSessionStart(game.name);

    connect(session, &GameSession::sessionEnded,
            this, &GameManager::onSessionEnded);

    m_activeSessions.append(session);
    game.lastPlayed = QDateTime::currentDateTime();

    session->start();

    // Notify the ui about the `lastPlayed` change
    emit gamesChanged();
    qInfo() << "Games Changed (launch)";
}

// Record a session on game closed
// see GameManager::launchGame for connection to the GameSession::sessionEnded signal
void GameManager::onSessionEnded(GameSession *session)
{
    Game& game = m_games[session->gameId()];

    // Update in-memory stats for UI only
    game.totalPlaytimeSec += session->durationSeconds();
    game.lastPlayed = QDateTime::currentDateTime();

    // Persist session in DB (handles total playtime + lastPlayed)
    m_repository->recordSessionEnd(game.name, session->durationSeconds());

    // Remove the session from active sessions
    m_activeSessions.removeOne(session);
    session->deleteLater();

    // Notify the ui about the `totalPlaytime` and `lastPlayed` changes
    emit gamesChanged();
    qInfo() << "Games Changed (end)";

    // Hack: force a UI update
    if(m_sortIndex == 0) {
        setSortMode(1);
        setSortMode(0);
    }
    else {
        int tmp = m_sortIndex;
        setSortMode(0);
        setSortMode(tmp);
    }
}

// Add a new game to the library
void GameManager::addGame(const QString &name, const QString &exePath, const QString &posterUrl)
{
    Game game;
    game.name = name;
    game.executablePath = exePath;
    game.posterUrl = posterUrl;
    game.dateAdded = QDateTime::currentDateTime();

    // Add the game if it's not already in the db
    for(auto& g : m_games) {
        if(g.name == game.name) {
            qWarning() << "Game " << game.name << "already exists";
            return;
        }
    }

    // Add to in-memory m_games list
    m_games.append(game);

    // Persist to DB
    m_repository->addGame(game);

    // Keep the installed-state cache in sync
    refreshInstalledCache();

    // Notify the ui about the new game in `m_games`
    emit gamesChanged();
}

// Remove a game from the library
void GameManager::removeGame(const QString &name)
{
    // Find and remove from in-memory list
    for(int i = 0; i < m_games.size(); ++i) {
        if(m_games[i].name == name) {
            qInfo() << "Removing game:" << name;
            m_games.removeAt(i);
            // Remove from database
            m_repository->removeGame(name);
            // Keep the installed-state cache in sync
            refreshInstalledCache();
            // Notify the UI
            emit gamesChanged();
            return;
        }
    }
    qWarning() << "Game" << name << "not found, cannot remove";
}

// Update info about a game
// From QML, pass a js object with fields defined in the Game class
void GameManager::updateGame(const QString &name, const QVariantMap& fields)
{
    for(auto& g : m_games) {
        if(g.name == name) {
            qInfo() << "Updating " << g.name;

            // Update the in-memory copy of the game
            if (fields.contains("name"))
            {
                g.name = fields["name"].toString();
                qInfo() << "  Updated name:" << g.name;
            }

            if (fields.contains("executablePath")){
                g.executablePath = fields["executablePath"].toString();
                qInfo() << "  Updated executablePath:" << g.executablePath;
            }

            if (fields.contains("posterUrl")) {
                g.posterUrl = fields["posterUrl"].toString();
                qInfo() << "  Updated posterUrl:" << g.posterUrl;
            }

            if (fields.contains("totalPlaytimeSec")) {
                g.totalPlaytimeSec = fields["totalPlaytimeSec"].toLongLong();
                qInfo() << "  Updated totalPlaytimeSec:" << g.totalPlaytimeSec;
            }

            if (fields.contains("lastPlayed")) {
                g.lastPlayed = fields["lastPlayed"].toDateTime();
                qInfo() << "  Updated lastPlayed:" << g.lastPlayed;
            }

            // Persist changes to this game in the db
            m_repository->updateGame(g);

            // Executable may have changed; refresh the installed-state cache
            refreshInstalledCache();

            break;
        }
    }

    // Notify the ui about the updated fields
    emit gamesChanged();
}

// Sort Mode 0: playtime
// Sort Mode 1: last played date
// Sort Mode 2: added
void GameManager::setSortMode(int sortIndex) {
    if (m_sortIndex == sortIndex)
        return;

    m_sortIndex = sortIndex;
    emit sortModeChanged();
}

void GameManager::setAscending(bool isAscending)
{
    if (m_isAscending == isAscending)
        return;

    m_isAscending = isAscending;
    emit ascendingChanged();
}

void GameManager::setFilterText(const QString &filterText)
{
    if (m_filterText == filterText)
        return;

    m_filterText = filterText;
    emit filterTextChanged();
}

// Filter and Sort the displayGames list when necessary
void GameManager::rebuildDisplayGames()
{
    m_displayGames.clear();

    // 1. filter
    for (const Game &g : m_games) {
        if (m_filterText.isEmpty() ||
            g.name.contains(m_filterText, Qt::CaseInsensitive)) {
            m_displayGames.push_back(g);
        }
    }

    // 2. sort
    // NOTE: the comparator must be a strict weak ordering for std::sort
    // (comp(a, a) must be false). Reversing by negating "<=" style results
    // breaks that and can crash on equal keys, so we swap the arguments
    // instead of negating the comparison.
    auto keyGreater = [this](const Game &x, const Game &y) -> bool {
        switch (m_sortIndex) {
        case 0: return x.totalPlaytimeSec > y.totalPlaytimeSec;
        case 1: return x.lastPlayed       > y.lastPlayed;
        case 2: return x.dateAdded        > y.dateAdded;
        case 3: return x.name             < y.name;
        default: return false;
        }
    };

    std::sort(m_displayGames.begin(), m_displayGames.end(),
              [&](const Game &a, const Game &b) {
                  return m_isAscending ? keyGreater(a, b) : keyGreater(b, a);
              });

    emit displayGamesChanged();
}

int GameManager::getGameSessionCount(const QString &name) const
{
    return m_repository->getGameSessionCount(name);
}

qint64 GameManager::getGameMaxSessionDuration(const QString &name) const
{
    return m_repository->getGameMaxSessionDuration(name);
}

QVariantList GameManager::getPlaytimeChartData(const QString &name, int numberOfDays) const
{
    return m_repository->getPlaytimeChartData(name, numberOfDays);
}

QVariantList GameManager::getPlaytimeChartDataFullHistory(const QString &name) const {
    return m_repository->getPlaytimeChartDataFullHistory(name);
}

QVariantList GameManager::getYearlyPlaytimeHeatmap(int year) const {
    return m_repository->getYearlyPlaytimeHeatmap(year);
}

QVariantList GameManager::getHeatmapYears() const {
    return m_repository->getHeatmapYears();
}

QVariantList GameManager::getHourlyPlayDistribution(int year) const {
    return m_repository->getHourlyPlayDistribution(year);
}

bool GameManager::isGameInstalled(const QString &name) const
{
    // Fast path: the cache is populated at startup and refreshed on edits.
    auto it = m_installedCache.constFind(name);
    if (it != m_installedCache.constEnd())
        return it.value();

    // Fallback for a cache miss: check once, then remember it.
    for (const auto &g : m_games)
    {
        if (g.name != name)
            continue;

        const QString path = resolveExecutablePath(g.executablePath);
        const bool installed = !path.isEmpty() && QFileInfo::exists(path);
        m_installedCache.insert(name, installed);
        return installed;
    }

    return false;
}

void GameManager::refreshInstalledCache()
{
    m_installedCache.clear();
    m_installedCache.reserve(m_games.size());

    for (const Game &g : m_games) {
        const QString path = resolveExecutablePath(g.executablePath);
        m_installedCache.insert(g.name, !path.isEmpty() && QFileInfo::exists(path));
    }
}

QVariantList GameManager::getGameSessions(const QString &name) const {
    if (!m_repository) {
        qWarning() << "GameManager::getGameSessions - Repository is null";
        return QVariantList();
    }

    // Find the game in the list to verify it exists
    bool gameExists = false;
    for (const Game &game : m_games) {
        if (game.name == name) {
            gameExists = true;
            break;
        }
    }

    if (!gameExists || name == "") {
        qWarning() << "GameManager::getGameSessions - Game not found:" << name;
        return QVariantList();
    }

    // Delegate to the repository to get sessions
    QVariantList sessions = m_repository->getSessions(name);

    qDebug() << "GameManager::getGameSessions - Retrieved" << sessions.size() << "sessions for game:" << name;

    return sessions;
}

void GameManager::setCurrentGame(const QString &name) {
    // Update currentGame
    m_currentGame = name;
    emit currentGameChanged();

    // Also update currentGameSessions
    m_currentGameSessions = getGameSessions(m_currentGame);
    emit currentGameSessionsChanged();
}

// A suggested, timestamped export filename in the user's Documents folder.
QString GameManager::suggestedExportFilePath() const
{
    QString dir = QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation);
    if (dir.isEmpty())
        dir = QStandardPaths::writableLocation(QStandardPaths::HomeLocation);

    const QString stamp = QDateTime::currentDateTime().toString("yyyy-MM-dd HH-mm-ss");
    const QString name = QString("GHD Launcher Export %1.json").arg(stamp);
    return QUrl::fromLocalFile(QDir(dir).filePath(name)).toString();
}

// Export the whole library (games + sessions) to a JSON file.
QString GameManager::exportData(const QString &path)
{
    const QString filePath = resolvedFilePath(path);
    if (filePath.isEmpty())
        return "No export path was given.";

    QFile file(filePath);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate))
        return "Could not open file for writing: " + file.errorString();

    const QJsonObject data = m_repository->exportData();
    file.write(QJsonDocument(data).toJson(QJsonDocument::Indented));
    file.close();
    return QString();
}

// Import a previously exported JSON file. Games with the same name are
// overwritten (including their sessions); everything else is added.
QString GameManager::importData(const QString &path)
{
    const QString filePath = resolvedFilePath(path);
    if (filePath.isEmpty())
        return "No import path was given.";

    QFile file(filePath);
    if (!file.open(QIODevice::ReadOnly))
        return "Could not open file for reading: " + file.errorString();

    QJsonParseError parseError;
    const QJsonDocument doc = QJsonDocument::fromJson(file.readAll(), &parseError);
    file.close();

    if (parseError.error != QJsonParseError::NoError)
        return "Invalid JSON: " + parseError.errorString();
    if (!doc.isObject())
        return "Invalid backup file: expected a JSON object.";

    m_repository->importData(doc.object());

    // Reload the in-memory library from the restored data.
    m_games = m_repository->loadGames();
    refreshInstalledCache();
    emit gamesChanged();

    return QString();
}
