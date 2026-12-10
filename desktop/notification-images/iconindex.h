// SPDX-License-Identifier: MIT
#pragma once
#include <QHash>
#include <QMutex>
#include <QObject>
#include <QString>
#include <QStringList>
#include <memory>

namespace CybexOS {

struct IconScanConfig {
    QStringList iconDirs;
    QStringList pixmapDirs;
    QStringList preferredThemes;
};

// Pure background-safe scan of FreeDesktop icon themes and pixmaps directories.
// Returns icon stem -> file:// URL, selecting the best theme and size per name.
QHash<QString, QString> scanIconDirectories(const IconScanConfig &config);

// Builds the default scan configuration from Qt's active icon theme and XDG paths.
IconScanConfig defaultIconScanConfig();

class IconIndex final : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool ready READ ready NOTIFY readyChanged)
    Q_PROPERTY(int revision READ revision NOTIFY revisionChanged)
public:
    explicit IconIndex(QObject *parent = nullptr, bool autoStart = true);
    ~IconIndex() override;

    bool ready() const { return m_ready; }
    int revision() const { return m_revision; }

    Q_INVOKABLE QString path(const QString &name) const;
    Q_INVOKABLE void refresh();

    // Test hook: override directories/themes instead of reading process env.
    void setScanConfigForTesting(const IconScanConfig &config);

signals:
    void readyChanged();
    void revisionChanged();

private:
    struct Bridge {
        QMutex mutex;
        IconIndex *owner = nullptr;
    };

    void applyScanResult(int generation, QHash<QString, QString> entries);

    std::shared_ptr<Bridge> m_bridge;
    QHash<QString, QString> m_entries;
    bool m_ready = false;
    int m_revision = 0;
    bool m_scanning = false;
    bool m_rescanPending = false;
    int m_generation = 0;
    bool m_hasCustomConfig = false;
    IconScanConfig m_customConfig;
};

} // namespace CybexOS
