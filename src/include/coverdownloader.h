#pragma once

#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QPointer>
#include <QQueue>
#include <QUrlQuery>
#include <QVariantList>
#include <QVector>
#include <functional>

class QNetworkReply;

class CoverDownloader : public QObject
{
    Q_OBJECT

public:
    explicit CoverDownloader(QObject *parent = nullptr);

    Q_INVOKABLE void search(const QString &gameName);
    Q_INVOKABLE void download(int candidateIndex);
    Q_INVOKABLE void cancel();

signals:
    void statusChanged(const QString &status);
    void searchFinished(const QVariantList &candidates);
    void searchFailed(const QString &message);
    void coverReady(const QString &localPath);
    void coverFailed(const QString &message);

private:
    struct Candidate {
        QString title;
        QString imageUrl;
        QString pageUrl;
        int width = 0;
        int height = 0;
    };

    struct PageCandidate {
        QString title;
        double score = 0.0;
    };

    struct Request {
        QUrlQuery query;
        std::function<void(const QJsonObject &)> onOk;
        std::function<void(const QString &)> onErr;
        int retries = 0;
    };

    void enqueue(const Request &request);
    void pump();
    void sendNext();
    void handleSearch(const QJsonObject &root);
    void startNextPage();
    void parsePage(const QJsonObject &root);
    void fetchImageInfo(const QString &filename);
    void finishSearch();
    void fail(const QString &message);

    QNetworkAccessManager m_network;
    QQueue<Request> m_queue;
    QPointer<QNetworkReply> m_currentReply;
    bool m_busy = false;
    bool m_cancelled = false;
    bool m_firstRequest = true;
    quint64 m_generation = 0;

    QString m_gameName;
    QString m_currentPageTitle;
    QString m_lastError;
    QVector<PageCandidate> m_pages;
    QVector<Candidate> m_candidates;
    int m_pageAttempt = 0;
};
