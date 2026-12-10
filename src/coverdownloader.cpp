#include "coverdownloader.h"

#include <QBuffer>
#include <QDateTime>
#include <QDir>
#include <QHash>
#include <QImageReader>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QStandardPaths>
#include <QTimer>
#include <QUrl>

#include <algorithm>

namespace {

const char *kApi = "https://en.wikipedia.org/w/api.php";
const char *kUserAgent = "GHD-CoverTool/0.1 (personal game launcher cover-art prototype)";
constexpr int kRequestDelayMs = 900;
constexpr int kMaxCandidates = 3;
constexpr int kMaxPageAttempts = 6;
constexpr int kThumbWidth = 700;

const QStringList kBadTitles = {
    QStringLiteral("list of"),
    QStringLiteral("in video games"),
    QStringLiteral("the game awards"),
    QStringLiteral("game developers choice"),
    QStringLiteral("(film)"),
    QStringLiteral("(television"),
    QStringLiteral("(tv series)"),
    QStringLiteral("(novel)"),
    QStringLiteral("(soundtrack)"),
    QStringLiteral("video game characters"),
    QStringLiteral("fictional"),
    QStringLiteral("disambiguation"),
    QStringLiteral("community"),
    QStringLiteral("pre-release"),
    QStringLiteral("prerelease"),
    QStringLiteral("meme"),
    QStringLiteral("leak"),
    QStringLiteral("rumor"),
    QStringLiteral("rumour"),
};

const QStringList kBadImages = {
    QStringLiteral("icon"),
    QStringLiteral("symbol"),
    QStringLiteral("flag"),
    QStringLiteral("wikiquote"),
    QStringLiteral("wpvg"),
    QStringLiteral("oojs"),
    QStringLiteral("edit-ltr"),
    QStringLiteral("stub"),
    QStringLiteral("padlock"),
    QStringLiteral("question"),
    QStringLiteral("commons-logo"),
    QStringLiteral("screenshot"),
};

const QSet<QString> kStopWords = {
    QStringLiteral("the"), QStringLiteral("of"), QStringLiteral("and"),
    QStringLiteral("a"),   QStringLiteral("an"), QStringLiteral("in"),
    QStringLiteral("to"),  QStringLiteral("for"), QStringLiteral("with"),
    QStringLiteral("on"),  QStringLiteral("at"), QStringLiteral("by"),
    QStringLiteral("or"),  QStringLiteral("de"), QStringLiteral("la"),
    QStringLiteral("le"),
};

bool isBadTitle(const QString &title)
{
    const QString low = title.toLower();
    for (const QString &part : kBadTitles) {
        if (low.contains(part))
            return true;
    }
    return false;
}

bool isAllDigits(const QString &token)
{
    bool ok = false;
    token.toInt(&ok);
    return ok;
}

QPair<QString, QString> splitTitle(const QString &title)
{
    static const QRegularExpression re(
        QStringLiteral("^(.*?)\\s*\\(([^()]*)\\)\\s*$"));
    const QRegularExpressionMatch match = re.match(title);
    if (match.hasMatch())
        return {match.captured(1).trimmed(), match.captured(2).trimmed()};
    return {title.trimmed(), QString()};
}

QStringList normalizeTokens(const QString &text)
{
    QString value = text.normalized(QString::NormalizationForm_KD);
    QString cleaned;
    cleaned.reserve(value.size());
    for (const QChar ch : value) {
        if (ch.category() != QChar::Mark_NonSpacing)
            cleaned.append(ch.toLower());
    }
    cleaned.replace(QLatin1Char('&'), QStringLiteral(" and "));
    static const QRegularExpression apostrophe(QStringLiteral("['`]"));
    cleaned.remove(apostrophe);
    static const QRegularExpression nonWord(QStringLiteral("[^0-9a-z]+"));
    cleaned.replace(nonWord, QStringLiteral(" "));

    QStringList tokens = cleaned.split(QLatin1Char(' '), Qt::SkipEmptyParts);

    static const QHash<QString, int> roman = {
        {QStringLiteral("i"), 1},     {QStringLiteral("ii"), 2},
        {QStringLiteral("iii"), 3},   {QStringLiteral("iv"), 4},
        {QStringLiteral("v"), 5},     {QStringLiteral("vi"), 6},
        {QStringLiteral("vii"), 7},   {QStringLiteral("viii"), 8},
        {QStringLiteral("ix"), 9},    {QStringLiteral("x"), 10},
        {QStringLiteral("xi"), 11},   {QStringLiteral("xii"), 12},
    };
    static const QHash<QString, int> words = {
        {QStringLiteral("zero"), 0},      {QStringLiteral("one"), 1},
        {QStringLiteral("two"), 2},       {QStringLiteral("three"), 3},
        {QStringLiteral("four"), 4},      {QStringLiteral("five"), 5},
        {QStringLiteral("six"), 6},       {QStringLiteral("seven"), 7},
        {QStringLiteral("eight"), 8},     {QStringLiteral("nine"), 9},
        {QStringLiteral("ten"), 10},      {QStringLiteral("eleven"), 11},
        {QStringLiteral("twelve"), 12},   {QStringLiteral("thirteen"), 13},
        {QStringLiteral("fourteen"), 14}, {QStringLiteral("fifteen"), 15},
        {QStringLiteral("sixteen"), 16},  {QStringLiteral("seventeen"), 17},
        {QStringLiteral("eighteen"), 18}, {QStringLiteral("nineteen"), 19},
        {QStringLiteral("twenty"), 20},
    };

    if (!tokens.isEmpty()) {
        const auto it = roman.constFind(tokens.last());
        if (it != roman.constEnd())
            tokens.last() = QString::number(it.value());
    }
    for (QString &token : tokens) {
        const auto it = words.constFind(token);
        if (it != words.constEnd())
            token = QString::number(it.value());
    }
    return tokens;
}

QSet<QString> tokenSet(const QString &text)
{
    QSet<QString> result;
    for (const QString &token : normalizeTokens(text))
        result.insert(token);
    return result;
}

bool isSubset(const QSet<QString> &subset, const QSet<QString> &superset)
{
    for (const QString &value : subset) {
        if (!superset.contains(value))
            return false;
    }
    return true;
}

int matchedCount(const QSet<QString> &wanted, const QSet<QString> &have)
{
    int count = 0;
    for (const QString &value : wanted) {
        if (have.contains(value))
            ++count;
    }
    return count;
}

QSet<QString> yearsIn(const QString &text)
{
    static const QRegularExpression yearRe(
        QStringLiteral("\\b(?:19|20)\\d{2}\\b"));
    QSet<QString> years;
    auto it = yearRe.globalMatch(text);
    while (it.hasNext())
        years.insert(it.next().captured(0));
    return years;
}

double titleScore(const QString &title, const QString &name, int rank)
{
    const auto parts = splitTitle(title);
    const QString &base = parts.first;
    const QString &qualifier = parts.second;

    const QSet<QString> wanted = tokenSet(name);
    const QSet<QString> have = tokenSet(base);
    const int matched = matchedCount(wanted, have);

    double score = (10 - rank) * 0.5 + matched * 3.0;
    if (wanted == have)
        score += 6.0;
    else if (isSubset(wanted, have))
        score += 3.0;

    static const QRegularExpression colonRe(
        QStringLiteral("^\\s*%1\\s*:"),
        QRegularExpression::CaseInsensitiveOption);
    const QRegularExpression nameColon(colonRe.pattern().arg(
        QRegularExpression::escape(name)),
        QRegularExpression::CaseInsensitiveOption);
    const bool legitSubtitle = nameColon.match(title).hasMatch();

    if (legitSubtitle) {
        score += 3.0;
    } else if (wanted != have) {
        int extras = 0;
        for (const QString &token : have - wanted) {
            if (!kStopWords.contains(token) && !isAllDigits(token))
                ++extras;
        }
        score -= std::min(extras, 3) * 3.0;
    }

    if (qualifier.contains(QStringLiteral("video game"), Qt::CaseInsensitive))
        score += 3.0;

    const QSet<QString> years = yearsIn(name);
    if (!years.isEmpty()) {
        const QSet<QString> titleYears = yearsIn(title);
        bool overlap = false;
        for (const QString &year : years) {
            if (titleYears.contains(year)) {
                overlap = true;
                break;
            }
        }
        if (overlap)
            score += 4.0;
        else if (!titleYears.isEmpty())
            score -= 12.0;
        else
            score -= 4.0;
    }

    if (isBadTitle(title))
        score -= 10.0;
    return score;
}

QString attrValue(const QString &tag, const QString &name)
{
    const QString escaped = QRegularExpression::escape(name);
    static const QRegularExpression doubleQuoted(
        QStringLiteral("\\b%1\\s*=\\s*\"([^\"]*)\""));
    static const QRegularExpression singleQuoted(
        QStringLiteral("\\b%1\\s*=\\s*'([^']*)'"));

    QRegularExpression re(doubleQuoted.pattern().arg(escaped),
                          QRegularExpression::CaseInsensitiveOption);
    QRegularExpressionMatch match = re.match(tag);
    if (match.hasMatch())
        return match.captured(1);

    re.setPattern(singleQuoted.pattern().arg(escaped));
    match = re.match(tag);
    return match.hasMatch() ? match.captured(1) : QString();
}

QString extractInfobox(const QString &html)
{
    static const QRegularExpression startRe(
        QStringLiteral("<table[^>]*class=\"[^\"]*infobox[^\"]*\"[^>]*>"),
        QRegularExpression::CaseInsensitiveOption);
    const QRegularExpressionMatch start = startRe.match(html);
    if (!start.hasMatch())
        return {};

    const qsizetype startPos = start.capturedStart();
    static const QRegularExpression tagRe(
        QStringLiteral("<table\\b[^>]*>|</table\\s*>"),
        QRegularExpression::CaseInsensitiveOption);

    int depth = 0;
    auto it = tagRe.globalMatch(html, startPos);
    while (it.hasNext()) {
        const QRegularExpressionMatch tag = it.next();
        if (tag.captured(0).startsWith(QStringLiteral("</")))
            --depth;
        else
            ++depth;
        if (depth == 0)
            return html.mid(startPos, tag.capturedEnd() - startPos);
    }
    return html.mid(startPos);
}

QString filenameFromUrl(const QString &url)
{
    QString full = url;
    if (full.startsWith(QStringLiteral("//")))
        full.prepend(QStringLiteral("https:"));
    const QString path = QUrl(full).path();

    static const QRegularExpression re(
        QStringLiteral("/(?:thumb/)?[0-9a-fA-F]/[0-9a-fA-F]{2}/([^/]+)"));
    const QRegularExpressionMatch match = re.match(path);
    if (!match.hasMatch())
        return {};
    return QUrl::fromPercentEncoding(match.captured(1).toUtf8())
        .replace(QLatin1Char('_'), QLatin1Char(' '));
}

QString firstInfoboxImage(const QString &html)
{
    const QString box = extractInfobox(html);
    if (box.isEmpty())
        return {};

    static const QRegularExpression imgRe(
        QStringLiteral("<img\\b[^>]*>"),
        QRegularExpression::CaseInsensitiveOption);
    auto it = imgRe.globalMatch(box);
    while (it.hasNext()) {
        const QString tag = it.next().captured(0);
        const QString src = attrValue(tag, QStringLiteral("src"));
        if (src.isEmpty())
            continue;

        const QString name = filenameFromUrl(src);
        if (name.isEmpty())
            continue;

        const QString lower = name.toLower();
        if (lower.endsWith(QStringLiteral(".svg")))
            continue;

        bool bad = false;
        for (const QString &word : kBadImages) {
            if (lower.contains(word)) {
                bad = true;
                break;
            }
        }
        if (bad)
            continue;

        bool okWidth = false;
        bool okHeight = false;
        const int width = attrValue(tag, QStringLiteral("width")).toInt(&okWidth);
        const int height = attrValue(tag, QStringLiteral("height")).toInt(&okHeight);
        if (okWidth && okHeight && std::min(width, height) < 80)
            continue;

        return name;
    }
    return {};
}

QString slugify(const QString &text)
{
    QString value = text.normalized(QString::NormalizationForm_KD).toLower();
    QString result;
    for (const QChar ch : value) {
        if (ch.category() == QChar::Mark_NonSpacing)
            continue;
        if (ch.isLetterOrNumber()) {
            result.append(ch);
        } else if (!result.isEmpty() && !result.endsWith(QLatin1Char('-'))) {
            result.append(QLatin1Char('-'));
        }
    }
    while (result.endsWith(QLatin1Char('-')))
        result.chop(1);
    if (result.isEmpty())
        result = QStringLiteral("cover");
    return result.left(60);
}

QString apiError(const QJsonObject &root)
{
    const QJsonObject error = root.value(QStringLiteral("error")).toObject();
    if (error.isEmpty())
        return {};
    const QString info = error.value(QStringLiteral("info")).toString();
    return info.isEmpty() ? error.value(QStringLiteral("code")).toString() : info;
}

} // namespace

CoverDownloader::CoverDownloader(QObject *parent)
    : QObject(parent)
{
}

void CoverDownloader::search(const QString &gameName)
{
    cancel();
    m_cancelled = false;
    m_generation++;
    m_busy = false;
    m_firstRequest = true;
    m_gameName = gameName.trimmed();
    m_currentPageTitle.clear();
    m_lastError.clear();
    m_pages.clear();
    m_candidates.clear();
    m_pageAttempt = 0;

    emit statusChanged(tr("Searching for '%1'...").arg(m_gameName));

    QUrlQuery query;
    query.addQueryItem(QStringLiteral("action"), QStringLiteral("query"));
    query.addQueryItem(QStringLiteral("list"), QStringLiteral("search"));
    query.addQueryItem(QStringLiteral("srsearch"), m_gameName + QStringLiteral(" Game"));
    query.addQueryItem(QStringLiteral("srlimit"), QStringLiteral("10"));
    query.addQueryItem(QStringLiteral("srnamespace"), QStringLiteral("0"));
    query.addQueryItem(QStringLiteral("srprop"), QStringLiteral("title"));
    query.addQueryItem(QStringLiteral("format"), QStringLiteral("json"));
    query.addQueryItem(QStringLiteral("formatversion"), QStringLiteral("2"));
    query.addQueryItem(QStringLiteral("maxlag"), QStringLiteral("5"));

    Request request;
    request.query = query;
    request.onOk = [this](const QJsonObject &root) { handleSearch(root); };
    request.onErr = [this](const QString &message) { fail(message); };
    enqueue(request);
}

void CoverDownloader::download(int candidateIndex)
{
    if (candidateIndex < 0 || candidateIndex >= m_candidates.size()) {
        emit coverFailed(tr("That cover is no longer available. Try searching again."));
        return;
    }

    emit statusChanged(tr("Downloading cover..."));
    const Candidate candidate = m_candidates.at(candidateIndex);

    QNetworkRequest request(QUrl(candidate.imageUrl));
    request.setHeader(QNetworkRequest::UserAgentHeader, QString::fromLatin1(kUserAgent));
    request.setAttribute(QNetworkRequest::RedirectPolicyAttribute,
                         QNetworkRequest::NoLessSafeRedirectPolicy);

    QNetworkReply *reply = m_network.get(request);
    m_currentReply = reply;
    const quint64 generation = m_generation;
    connect(reply, &QNetworkReply::finished, this, [this, reply, generation] {
        reply->deleteLater();
        if (m_currentReply == reply)
            m_currentReply = nullptr;
        if (generation != m_generation || m_cancelled)
            return;

        if (reply->error() != QNetworkReply::NoError) {
            emit coverFailed(tr("Could not download the selected cover. "
                                "Check your connection and try again."));
            return;
        }

        const QByteArray data = reply->readAll();
        if (data.isEmpty()) {
            emit coverFailed(tr("The downloaded cover was empty."));
            return;
        }

        QBuffer buffer;
        buffer.setData(data);
        buffer.open(QIODevice::ReadOnly);
        QImageReader reader(&buffer);
        QString format = QString::fromLatin1(reader.format()).toLower();
        if (format.isEmpty()) {
            emit coverFailed(tr("The downloaded file is not a valid image."));
            return;
        }
        if (format == QStringLiteral("jpeg"))
            format = QStringLiteral("jpg");

        const QString dirPath =
            QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation)
            + QStringLiteral("/covers");
        if (!QDir().mkpath(dirPath)) {
            emit coverFailed(tr("Could not create the local cover folder."));
            return;
        }

        const QString fileName =
            slugify(m_gameName) + QLatin1Char('-')
            + QString::number(QDateTime::currentMSecsSinceEpoch())
            + QLatin1Char('.') + format;
        const QString path = dirPath + QLatin1Char('/') + fileName;

        QSaveFile file(path);
        if (!file.open(QIODevice::WriteOnly)
            || file.write(data) != data.size()
            || !file.commit()) {
            emit coverFailed(tr("Could not save the cover to disk."));
            return;
        }

        emit coverReady(QUrl::fromLocalFile(path).toString(QUrl::FullyEncoded));
    });
}

void CoverDownloader::cancel()
{
    m_cancelled = true;
    m_generation++;
    m_queue.clear();
    m_busy = false;
    if (m_currentReply) {
        m_currentReply->abort();
        m_currentReply = nullptr;
    }
}

void CoverDownloader::enqueue(const Request &request)
{
    m_queue.enqueue(request);
    pump();
}

void CoverDownloader::pump()
{
    if (m_busy || m_cancelled || m_queue.isEmpty())
        return;

    m_busy = true;
    const int wait = m_firstRequest ? 0 : kRequestDelayMs;
    m_firstRequest = false;
    QTimer::singleShot(wait, this, &CoverDownloader::sendNext);
}

void CoverDownloader::sendNext()
{
    if (m_cancelled || m_queue.isEmpty()) {
        m_busy = false;
        return;
    }

    Request request = m_queue.dequeue();
    QUrl url(QString::fromLatin1(kApi));
    url.setQuery(request.query);

    QNetworkRequest networkRequest(url);
    networkRequest.setHeader(QNetworkRequest::UserAgentHeader,
                             QString::fromLatin1(kUserAgent));
    networkRequest.setAttribute(QNetworkRequest::RedirectPolicyAttribute,
                               QNetworkRequest::NoLessSafeRedirectPolicy);

    QNetworkReply *reply = m_network.get(networkRequest);
    m_currentReply = reply;
    const quint64 generation = m_generation;

    connect(reply, &QNetworkReply::finished, this,
            [this, reply, request = std::move(request), generation]() mutable {
        reply->deleteLater();
        if (generation != m_generation)
            return;
        if (m_currentReply == reply)
            m_currentReply = nullptr;
        if (m_cancelled) {
            m_busy = false;
            return;
        }

        const int status =
            reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();

        if (status == 429 && request.retries < 2) {
            request.retries++;
            m_busy = false;
            m_queue.prepend(request);
            QTimer::singleShot(5000, this, &CoverDownloader::pump);
            return;
        }

        if (reply->error() != QNetworkReply::NoError || status >= 400) {
            QString message;
            if (status == 429)
                message = tr("Wikipedia is rate-limiting requests. "
                             "Wait a few seconds and try again.");
            else if (status > 0)
                message = tr("Wikipedia returned HTTP %1. Try again in a moment.")
                              .arg(status);
            else
                message = tr("Could not reach Wikipedia. "
                             "Check your internet connection and try again.");
            m_busy = false;
            request.onErr(message);
            pump();
            return;
        }

        QJsonParseError parseError;
        const QJsonDocument document =
            QJsonDocument::fromJson(reply->readAll(), &parseError);
        if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
            m_busy = false;
            request.onErr(tr("Wikipedia sent an unexpected response."));
            pump();
            return;
        }

        const QJsonObject root = document.object();
        const QString error = apiError(root);
        if (!error.isEmpty()) {
            m_busy = false;
            request.onErr(error);
            pump();
            return;
        }

        m_busy = false;
        request.onOk(root);
        pump();
    });
}

void CoverDownloader::handleSearch(const QJsonObject &root)
{
    const QJsonArray results =
        root.value(QStringLiteral("query")).toObject()
            .value(QStringLiteral("search")).toArray();
    if (results.isEmpty()) {
        fail(tr("No Wikipedia article found for '%1'. "
                "Try a slightly different name.").arg(m_gameName));
        return;
    }

    QVector<PageCandidate> ranked;
    ranked.reserve(results.size());
    for (int rank = 0; rank < results.size(); ++rank) {
        const QString title =
            results.at(rank).toObject().value(QStringLiteral("title")).toString();
        if (title.isEmpty() || isBadTitle(title))
            continue;
        ranked.append({title, titleScore(title, m_gameName, rank)});
    }

    if (ranked.isEmpty()) {
        fail(tr("No usable Wikipedia article found for '%1'.").arg(m_gameName));
        return;
    }

    std::sort(ranked.begin(), ranked.end(),
              [](const PageCandidate &a, const PageCandidate &b) {
                  return a.score > b.score;
              });

    const double cutoff = std::max(6.0, ranked.first().score * 0.6);
    m_pages.clear();
    for (const PageCandidate &page : ranked) {
        if (page.score < cutoff)
            break;
        m_pages.append(page);
    }

    if (m_pages.isEmpty()) {
        fail(tr("No usable Wikipedia article found for '%1'.").arg(m_gameName));
        return;
    }
    startNextPage();
}

void CoverDownloader::startNextPage()
{
    if (m_cancelled)
        return;

    if (m_candidates.size() >= kMaxCandidates
        || m_pageAttempt >= kMaxPageAttempts
        || m_pageAttempt >= m_pages.size()) {
        finishSearch();
        return;
    }

    m_currentPageTitle = m_pages.at(m_pageAttempt).title;
    m_pageAttempt++;
    emit statusChanged(tr("Looking for candidate %1...").arg(m_pageAttempt));

    QUrlQuery query;
    query.addQueryItem(QStringLiteral("action"), QStringLiteral("parse"));
    query.addQueryItem(QStringLiteral("page"), m_currentPageTitle);
    query.addQueryItem(QStringLiteral("prop"), QStringLiteral("text"));
    query.addQueryItem(QStringLiteral("section"), QStringLiteral("0"));
    query.addQueryItem(QStringLiteral("redirects"), QStringLiteral("1"));
    query.addQueryItem(QStringLiteral("format"), QStringLiteral("json"));
    query.addQueryItem(QStringLiteral("formatversion"), QStringLiteral("2"));
    query.addQueryItem(QStringLiteral("maxlag"), QStringLiteral("5"));

    Request request;
    request.query = query;
    request.onOk = [this](const QJsonObject &root) { parsePage(root); };
    request.onErr = [this](const QString &message) {
        m_lastError = message;
        startNextPage();
    };
    enqueue(request);
}

void CoverDownloader::parsePage(const QJsonObject &root)
{
    const QJsonObject parse = root.value(QStringLiteral("parse")).toObject();
    const QJsonValue textValue = parse.value(QStringLiteral("text"));
    const QString html = textValue.isString()
        ? textValue.toString()
        : textValue.toObject().value(QStringLiteral("*")).toString();

    const QString filename = firstInfoboxImage(html);
    if (filename.isEmpty()) {
        startNextPage();
        return;
    }
    fetchImageInfo(filename);
}

void CoverDownloader::fetchImageInfo(const QString &filename)
{
    QUrlQuery query;
    query.addQueryItem(QStringLiteral("action"), QStringLiteral("query"));
    query.addQueryItem(QStringLiteral("titles"), QStringLiteral("File:") + filename);
    query.addQueryItem(QStringLiteral("prop"), QStringLiteral("imageinfo"));
    query.addQueryItem(QStringLiteral("iiprop"), QStringLiteral("url|size|mime"));
    query.addQueryItem(QStringLiteral("iiurlwidth"), QString::number(kThumbWidth));
    query.addQueryItem(QStringLiteral("format"), QStringLiteral("json"));
    query.addQueryItem(QStringLiteral("formatversion"), QStringLiteral("2"));
    query.addQueryItem(QStringLiteral("maxlag"), QStringLiteral("5"));

    Request request;
    request.query = query;
    request.onOk = [this](const QJsonObject &root) {
        const QJsonArray pages =
            root.value(QStringLiteral("query")).toObject()
                .value(QStringLiteral("pages")).toArray();
        if (pages.isEmpty()) {
            startNextPage();
            return;
        }

        const QJsonArray infoArray =
            pages.first().toObject().value(QStringLiteral("imageinfo")).toArray();
        if (infoArray.isEmpty()) {
            startNextPage();
            return;
        }

        const QJsonObject info = infoArray.first().toObject();
        const QString mime = info.value(QStringLiteral("mime")).toString();
        const int width = info.value(QStringLiteral("width")).toInt();
        const int height = info.value(QStringLiteral("height")).toInt();
        const bool supported = mime == QStringLiteral("image/jpeg")
            || mime == QStringLiteral("image/png")
            || mime == QStringLiteral("image/webp");
        if (!supported || width <= 0 || height <= 0
            || std::min(width, height) < 150) {
            startNextPage();
            return;
        }

        const QString thumbUrl = info.value(QStringLiteral("thumburl")).toString();
        const QString imageUrl = thumbUrl.isEmpty()
            ? info.value(QStringLiteral("url")).toString()
            : thumbUrl;
        if (imageUrl.isEmpty()) {
            startNextPage();
            return;
        }

        Candidate candidate;
        candidate.title = m_currentPageTitle;
        candidate.imageUrl = imageUrl;
        candidate.pageUrl = QStringLiteral("https://en.wikipedia.org/wiki/")
            + QString(m_currentPageTitle).replace(QLatin1Char(' '), QLatin1Char('_'));
        candidate.width = width;
        candidate.height = height;
        m_candidates.append(candidate);
        startNextPage();
    };
    request.onErr = [this](const QString &message) {
        m_lastError = message;
        startNextPage();
    };
    enqueue(request);
}

void CoverDownloader::finishSearch()
{
    if (m_cancelled)
        return;

    if (m_candidates.isEmpty()) {
        fail(m_lastError.isEmpty()
                 ? tr("Found a Wikipedia article, but no usable cover image "
                      "for '%1'. Try a different name.").arg(m_gameName)
                 : m_lastError);
        return;
    }

    emit statusChanged(tr("Found %1 cover(s). Pick one.")
                           .arg(m_candidates.size()));

    QVariantList list;
    for (const Candidate &candidate : m_candidates) {
        QVariantMap map;
        map.insert(QStringLiteral("title"), candidate.title);
        map.insert(QStringLiteral("imageUrl"), candidate.imageUrl);
        map.insert(QStringLiteral("pageUrl"), candidate.pageUrl);
        map.insert(QStringLiteral("width"), candidate.width);
        map.insert(QStringLiteral("height"), candidate.height);
        list.append(map);
    }
    emit searchFinished(list);
}

void CoverDownloader::fail(const QString &message)
{
    if (m_cancelled)
        return;
    m_queue.clear();
    m_busy = false;
    emit searchFailed(message);
}
