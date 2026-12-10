// SPDX-License-Identifier: MIT
#include "iconindex.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QIcon>
#include <QMetaObject>
#include <QMutexLocker>
#include <QSet>
#include <QTextStream>
#include <QThreadPool>
#include <QUrl>

#include <dirent.h>
#include <sys/stat.h>

#include <string>
#include <unordered_set>
#include <utility>
#include <vector>

namespace CybexOS {

namespace {

struct DirKey {
    dev_t dev;
    ino_t ino;
    bool operator==(const DirKey &other) const noexcept {
        return dev == other.dev && ino == other.ino;
    }
};

struct DirKeyHash {
    size_t operator()(const DirKey &key) const noexcept {
        return std::hash<unsigned long long>{}(static_cast<unsigned long long>(key.dev))
            ^ (std::hash<unsigned long long>{}(static_cast<unsigned long long>(key.ino)) << 1);
    }
};

enum class ExtKind { None, Svg, Png, Xpm };

struct Candidate {
    int themePriority;
    int quality;
    int baseDirIndex;
    QString path;

    bool beats(const Candidate &other) const noexcept {
        if (themePriority != other.themePriority)
            return themePriority < other.themePriority;
        if (quality != other.quality)
            return quality > other.quality;
        return baseDirIndex < other.baseDirIndex;
    }
};

ExtKind classifyExtension(const QString &fileName, QString *stemOut) {
    const qsizetype dot = fileName.lastIndexOf(QLatin1Char('.'));
    if (dot <= 0)
        return ExtKind::None;
    const QStringView ext = QStringView(fileName).mid(dot + 1);
    ExtKind kind = ExtKind::None;
    if (ext.compare(u"svg", Qt::CaseInsensitive) == 0 || ext.compare(u"svgz", Qt::CaseInsensitive) == 0)
        kind = ExtKind::Svg;
    else if (ext.compare(u"png", Qt::CaseInsensitive) == 0)
        kind = ExtKind::Png;
    else if (ext.compare(u"xpm", Qt::CaseInsensitive) == 0)
        kind = ExtKind::Xpm;
    if (kind != ExtKind::None && stemOut)
        *stemOut = fileName.left(dot);
    return kind;
}

int parseSizeComponent(const QString &segment) {
    if (segment.isEmpty())
        return 0;
    QString core = segment;
    int scale = 1;
    const qsizetype at = core.indexOf(QLatin1Char('@'));
    if (at > 0) {
        bool scaleOk = false;
        const int parsedScale = core.mid(at + 1).remove(QLatin1Char('x')).toInt(&scaleOk);
        if (scaleOk && parsedScale > 0 && parsedScale <= 8)
            scale = parsedScale;
        core = core.left(at);
    }
    const qsizetype x = core.indexOf(QLatin1Char('x'));
    if (x > 0) {
        bool okW = false;
        bool okH = false;
        const int w = core.left(x).toInt(&okW);
        const int h = core.mid(x + 1).toInt(&okH);
        if (okW && okH && w > 0 && h > 0)
            return std::min(w, h) * scale;
        return 0;
    }
    bool ok = false;
    const int value = core.toInt(&ok);
    return (ok && value >= 8 && value <= 2048) ? value * scale : 0;
}

struct DirHints {
    bool scalable = false;
    bool symbolic = false;
    int size = 0;
};

DirHints updateHints(DirHints hints, const QString &segment) {
    if (segment.compare(QLatin1String("scalable"), Qt::CaseInsensitive) == 0) {
        hints.scalable = true;
    } else if (segment.compare(QLatin1String("symbolic"), Qt::CaseInsensitive) == 0) {
        hints.symbolic = true;
    } else {
        const int parsed = parseSizeComponent(segment);
        if (parsed > 0)
            hints.size = parsed;
    }
    return hints;
}

int scoreCandidate(const QString &stem, ExtKind ext, const DirHints &hints) {
    const bool wantsSymbolic = stem.endsWith(QLatin1String("-symbolic"));
    if (wantsSymbolic) {
        if (ext == ExtKind::Svg)
            return (hints.symbolic || hints.scalable) ? 100 : 95;
        if (ext == ExtKind::Png)
            return hints.size >= 48 ? 80 : 60;
        return 20;
    }
    if (ext == ExtKind::Svg)
        return hints.symbolic ? 60 : 100;
    if (ext == ExtKind::Png) {
        if (hints.size >= 128 && hints.size <= 256)
            return 98;
        if (hints.size >= 64 && hints.size < 128)
            return 96;
        if (hints.size >= 48 && hints.size < 64)
            return 92;
        if (hints.size > 256)
            return 90;
        if (hints.size >= 32)
            return 75;
        if (hints.size >= 22)
            return 55;
        if (hints.size > 0)
            return 35;
        return 70;
    }
    return 15;
}

QStringList parseThemeInherits(const QString &indexPath) {
    QFile file(indexPath);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text))
        return {};
    QTextStream stream(&file);
    bool inIconTheme = false;
    while (!stream.atEnd()) {
        const QString line = stream.readLine().trimmed();
        if (line.isEmpty() || line.startsWith(QLatin1Char('#')))
            continue;
        if (line.startsWith(QLatin1Char('[')) && line.endsWith(QLatin1Char(']'))) {
            inIconTheme = (line == QLatin1String("[Icon Theme]"));
            continue;
        }
        if (inIconTheme && line.startsWith(QLatin1String("Inherits="))) {
            QStringList result;
            const QStringList parts = line.mid(9).split(QLatin1Char(','), Qt::SkipEmptyParts);
            for (const QString &part : parts) {
                const QString trimmed = part.trimmed();
                if (!trimmed.isEmpty() && trimmed != QLatin1String("default"))
                    result.append(trimmed);
            }
            return result;
        }
    }
    return {};
}

QStringList resolveThemeOrder(const QStringList &iconDirs, const QStringList &preferredThemes) {
    QStringList queue;
    QSet<QString> seen;
    auto enqueue = [&](const QString &name) {
        const QString trimmed = name.trimmed();
        if (trimmed.isEmpty() || trimmed == QLatin1String("default")
                || trimmed.contains(QLatin1Char('/')) || seen.contains(trimmed))
            return;
        seen.insert(trimmed);
        queue.append(trimmed);
    };

    for (const QString &theme : preferredThemes)
        enqueue(theme);

    for (qsizetype index = 0; index < queue.size(); ++index) {
        const QString theme = queue.at(index);
        for (const QString &baseDir : iconDirs) {
            const QString indexPath = baseDir + QLatin1Char('/') + theme + QLatin1String("/index.theme");
            if (QFileInfo::exists(indexPath)) {
                for (const QString &parent : parseThemeInherits(indexPath))
                    enqueue(parent);
            }
        }
    }

    // Standard desktop fallbacks if not already reached via Inherits=.
    enqueue(QStringLiteral("Adwaita"));
    enqueue(QStringLiteral("hicolor"));
    return queue;
}

void recordCandidate(QHash<QString, Candidate> &best, const QString &stem, Candidate candidate) {
    auto it = best.find(stem);
    if (it == best.end() || candidate.beats(it.value()))
        best.insert(stem, std::move(candidate));
}

void scanFlatDirectory(const QString &dirPath, int themePriority, int baseDirIndex,
                       QHash<QString, Candidate> &best) {
    const QByteArray encoded = QFile::encodeName(dirPath);
    DIR *dir = opendir(encoded.constData());
    if (!dir)
        return;

    while (const dirent *entry = readdir(dir)) {
        const char *raw = entry->d_name;
        if (raw[0] == '.')
            continue;
        const QString name = QFile::decodeName(raw);
        QString stem;
        const ExtKind ext = classifyExtension(name, &stem);
        if (ext == ExtKind::None)
            continue;

        const QString fullPath = dirPath + QLatin1Char('/') + name;
        const QByteArray fullEncoded = QFile::encodeName(fullPath);
        if (entry->d_type != DT_REG) {
            struct stat st {};
            if (stat(fullEncoded.constData(), &st) != 0 || !S_ISREG(st.st_mode))
                continue;
        }
        const int quality = scoreCandidate(stem, ext, DirHints{});
        recordCandidate(best, stem, Candidate{themePriority, quality, baseDirIndex, fullPath});
    }
    closedir(dir);
}

void scanThemeTree(const QString &dirPath, int themePriority, int baseDirIndex,
                   int depth, const DirHints &hints,
                   std::unordered_set<DirKey, DirKeyHash> &visited,
                   QHash<QString, Candidate> &best) {
    constexpr int MaxDepth = 4;
    const QByteArray encoded = QFile::encodeName(dirPath);
    struct stat dirStat {};
    if (stat(encoded.constData(), &dirStat) != 0 || !S_ISDIR(dirStat.st_mode))
        return;
    const DirKey key{dirStat.st_dev, dirStat.st_ino};
    if (!visited.insert(key).second)
        return;

    DIR *dir = opendir(encoded.constData());
    if (!dir)
        return;

    std::vector<std::pair<QString, QString>> subdirs;
    while (const dirent *entry = readdir(dir)) {
        const char *raw = entry->d_name;
        if (raw[0] == '.')
            continue;
        const QString name = QFile::decodeName(raw);
        const QString fullPath = dirPath + QLatin1Char('/') + name;

        bool isDir = (entry->d_type == DT_DIR);
        bool isReg = (entry->d_type == DT_REG);
        if (!isDir && !isReg) {
            const QByteArray fullEncoded = QFile::encodeName(fullPath);
            struct stat st {};
            if (stat(fullEncoded.constData(), &st) != 0)
                continue;
            isDir = S_ISDIR(st.st_mode);
            isReg = S_ISREG(st.st_mode);
        }

        if (isDir) {
            if (depth < MaxDepth
                    && name != QLatin1String("cursors")
                    && name != QLatin1String("cursors_scalable")) {
                subdirs.emplace_back(name, fullPath);
            }
        } else if (isReg) {
            QString stem;
            const ExtKind ext = classifyExtension(name, &stem);
            if (ext == ExtKind::None)
                continue;
            const int quality = scoreCandidate(stem, ext, hints);
            recordCandidate(best, stem, Candidate{themePriority, quality, baseDirIndex, fullPath});
        }
    }
    closedir(dir);

    for (const auto &[segment, childPath] : subdirs) {
        scanThemeTree(childPath, themePriority, baseDirIndex, depth + 1,
                      updateHints(hints, segment), visited, best);
    }
}

void appendUniqueDir(QStringList &target, QSet<QString> &seen, const QString &path) {
    const QString cleaned = QDir::cleanPath(path);
    if (cleaned.isEmpty() || seen.contains(cleaned))
        return;
    seen.insert(cleaned);
    target.append(cleaned);
}

} // namespace

IconScanConfig defaultIconScanConfig() {
    IconScanConfig config;
    QSet<QString> seenIcons;
    QSet<QString> seenPixmaps;

    const QString home = qEnvironmentVariable("HOME", QDir::homePath());
    const QString dataHome = qEnvironmentVariable("XDG_DATA_HOME", home + QLatin1String("/.local/share"));
    if (!dataHome.isEmpty()) {
        appendUniqueDir(config.iconDirs, seenIcons, dataHome + QLatin1String("/icons"));
        appendUniqueDir(config.pixmapDirs, seenPixmaps, dataHome + QLatin1String("/pixmaps"));
    }
    if (!home.isEmpty())
        appendUniqueDir(config.iconDirs, seenIcons, home + QLatin1String("/.icons"));

    const QString dataDirsEnv = qEnvironmentVariable("XDG_DATA_DIRS", QStringLiteral("/usr/local/share:/usr/share"));
    for (const QString &dir : dataDirsEnv.split(QLatin1Char(':'), Qt::SkipEmptyParts)) {
        appendUniqueDir(config.iconDirs, seenIcons, dir + QLatin1String("/icons"));
        appendUniqueDir(config.pixmapDirs, seenPixmaps, dir + QLatin1String("/pixmaps"));
    }
    appendUniqueDir(config.pixmapDirs, seenPixmaps, QStringLiteral("/usr/share/pixmaps"));

    const QString activeTheme = QIcon::themeName();
    if (!activeTheme.isEmpty())
        config.preferredThemes.append(activeTheme);
    const QString fallbackTheme = QIcon::fallbackThemeName();
    if (!fallbackTheme.isEmpty())
        config.preferredThemes.append(fallbackTheme);

    return config;
}

QHash<QString, QString> scanIconDirectories(const IconScanConfig &config) {
    const QStringList themes = resolveThemeOrder(config.iconDirs, config.preferredThemes);
    QHash<QString, Candidate> best;
    best.reserve(4096);

    for (qsizetype themeIndex = 0; themeIndex < themes.size(); ++themeIndex) {
        const QString &theme = themes.at(themeIndex);
        std::unordered_set<DirKey, DirKeyHash> visited;
        for (qsizetype baseIndex = 0; baseIndex < config.iconDirs.size(); ++baseIndex) {
            const QString themeDir = config.iconDirs.at(baseIndex) + QLatin1Char('/') + theme;
            scanThemeTree(themeDir, static_cast<int>(themeIndex), static_cast<int>(baseIndex),
                          0, DirHints{}, visited, best);
        }
    }

    const int flatPriority = static_cast<int>(themes.size());
    for (qsizetype baseIndex = 0; baseIndex < config.iconDirs.size(); ++baseIndex)
        scanFlatDirectory(config.iconDirs.at(baseIndex), flatPriority, static_cast<int>(baseIndex), best);

    const int pixmapPriority = flatPriority + 1;
    for (qsizetype baseIndex = 0; baseIndex < config.pixmapDirs.size(); ++baseIndex)
        scanFlatDirectory(config.pixmapDirs.at(baseIndex), pixmapPriority, static_cast<int>(baseIndex), best);

    QHash<QString, QString> urls;
    urls.reserve(best.size());
    for (auto it = best.cbegin(); it != best.cend(); ++it)
        urls.insert(it.key(), QUrl::fromLocalFile(it.value().path).toString());
    return urls;
}

IconIndex::IconIndex(QObject *parent, bool autoStart)
    : QObject(parent), m_bridge(std::make_shared<Bridge>()) {
    m_bridge->owner = this;
    if (autoStart)
        refresh();
}

IconIndex::~IconIndex() {
    QMutexLocker locker(&m_bridge->mutex);
    m_bridge->owner = nullptr;
}

void IconIndex::setScanConfigForTesting(const IconScanConfig &config) {
    m_customConfig = config;
    m_hasCustomConfig = true;
}

QString IconIndex::path(const QString &name) const {
    if (name.isEmpty())
        return {};
    if (name.startsWith(QLatin1String("file://"))) {
        const QString local = QUrl(name).toLocalFile();
        return (!local.isEmpty() && QFileInfo::exists(local)) ? name : QString();
    }
    if (name.startsWith(QLatin1Char('/')))
        return QFileInfo::exists(name) ? QUrl::fromLocalFile(name).toString() : QString();
    if (name.contains(QLatin1Char('/')) || name.contains(QLatin1Char('\\'))
            || name == QLatin1String(".") || name == QLatin1String(".."))
        return {};

    auto it = m_entries.constFind(name);
    if (it != m_entries.constEnd())
        return it.value();

    QString stem;
    if (classifyExtension(name, &stem) != ExtKind::None) {
        it = m_entries.constFind(stem);
        if (it != m_entries.constEnd())
            return it.value();
    }
    return {};
}

void IconIndex::refresh() {
    if (m_scanning) {
        m_rescanPending = true;
        return;
    }
    m_scanning = true;
    const int generation = ++m_generation;
    const IconScanConfig config = m_hasCustomConfig ? m_customConfig : defaultIconScanConfig();
    const std::shared_ptr<Bridge> bridge = m_bridge;

    QThreadPool::globalInstance()->start([bridge, generation, config]() {
        QHash<QString, QString> scanned = scanIconDirectories(config);
        QMutexLocker locker(&bridge->mutex);
        if (!bridge->owner)
            return;
        IconIndex *target = bridge->owner;
        QMetaObject::invokeMethod(target, [target, generation, entries = std::move(scanned)]() mutable {
            target->applyScanResult(generation, std::move(entries));
        }, Qt::QueuedConnection);
    });
}

void IconIndex::applyScanResult(int generation, QHash<QString, QString> entries) {
    if (generation != m_generation)
        return;
    m_scanning = false;

    const bool firstReady = !m_ready;
    const bool changed = firstReady || (m_entries != entries);
    if (changed) {
        m_entries = std::move(entries);
        if (firstReady) {
            m_ready = true;
            emit readyChanged();
        }
        ++m_revision;
        emit revisionChanged();
    }

    if (m_rescanPending) {
        m_rescanPending = false;
        refresh();
    }
}

} // namespace CybexOS
