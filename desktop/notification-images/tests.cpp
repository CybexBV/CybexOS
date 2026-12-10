// SPDX-License-Identifier: MIT
#include "iconindex.h"
#include "imagefingerprints.h"
#include <QDir>
#include <QFile>
#include <QGuiApplication>
#include <QQmlComponent>
#include <QQuickImageProvider>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QUrl>
#include <QtTest>
#include <memory>
#include <unistd.h>

class Provider final : public QQuickImageProvider {
public:
    explicit Provider(ImageType type = Image) : QQuickImageProvider(type) {}
    QHash<QString, QImage> images;
    int calls = 0;
    QImage requestImage(const QString &id, QSize *size, const QSize &) override {
        ++calls;
        const QImage image = images.value(id);
        *size = image.size();
        return image;
    }
    QPixmap requestPixmap(const QString &id, QSize *size, const QSize &) override {
        ++calls;
        const QImage image = images.value(id);
        *size = image.size();
        return QPixmap::fromImage(image);
    }
};

static QImage colored(QColor color = QColor(17, 51, 255), int width = 2, int height = 2) {
    QImage image(width, height, QImage::Format_RGBA8888);
    image.fill(color);
    return image;
}

static QString writeTestFile(const QTemporaryDir &tmp, const QString &rel, const QByteArray &data = "x") {
    const QString full = tmp.filePath(rel);
    if (!QDir().mkpath(QFileInfo(full).path()))
        return {};
    QFile file(full);
    if (!file.open(QIODevice::WriteOnly))
        return {};
    file.write(data);
    return full;
}

class FingerprintTests final : public QObject {
    Q_OBJECT
private slots:
    void contentRatherThanHandle() {
        QQmlEngine engine;
        auto *provider = new Provider;
        provider->images.insert("1/2", colored());
        provider->images.insert("7/8", colored());
        provider->images.insert("7/9", colored(Qt::red));
        engine.addImageProvider("qsimage", provider);
        CybexOS::ImageFingerprints fingerprints(&engine);
        const QString first = fingerprints.fingerprint("image://qsimage/1/2");
        QVERIFY(QRegularExpression("^sha256:[0-9a-f]{64}$").match(first).hasMatch());
        QCOMPARE(first, fingerprints.fingerprint("image://qsimage/7/8"));
        QVERIFY(first != fingerprints.fingerprint("image://qsimage/7/9"));
        QCOMPARE(provider->calls, 3);
        QVERIFY(fingerprints.error().isEmpty());
    }
    void dimensionsArePartOfIdentity() {
        QVERIFY(CybexOS::imageFingerprint(colored(Qt::red, 1, 2))
            != CybexOS::imageFingerprint(colored(Qt::red, 2, 1)));
    }
    void canonicalFormatsMatch() {
        const QImage image = colored();
        for (auto format : {QImage::Format_ARGB32, QImage::Format_RGB32,
                QImage::Format_ARGB32_Premultiplied, QImage::Format_RGB888})
            QCOMPARE(CybexOS::imageFingerprint(image), CybexOS::imageFingerprint(image.convertToFormat(format)));
    }
    void paddingIsExcluded() {
        QByteArray first(32, char(0x11)), second(40, char(0x77));
        QImage a(reinterpret_cast<uchar *>(first.data()), 2, 2, 16, QImage::Format_RGBA8888);
        QImage b(reinterpret_cast<uchar *>(second.data()), 2, 2, 20, QImage::Format_RGBA8888);
        // Do not use fill(), which may also initialize padding.
        for (int y = 0; y < 2; ++y)
            for (int x = 0; x < 2; ++x) {
                a.setPixelColor(x, y, QColor(1, 2, 3, 127));
                b.setPixelColor(x, y, QColor(1, 2, 3, 127));
            }
        QCOMPARE(CybexOS::imageFingerprint(a), CybexOS::imageFingerprint(b));
        QCOMPARE(first.at(8), char(0x11));
        QCOMPARE(second.at(8), char(0x77));
    }
    void unsupportedSourcesNeverFetch() {
        QQmlEngine engine;
        auto *provider = new Provider;
        engine.addImageProvider("qsimage", provider);
        CybexOS::ImageFingerprints fingerprints(&engine);
        const QStringList sources = {"", "/tmp/image", "file:///tmp/image", "https://example.org/x",
            "image://other/1/2", "image://qsimage/1", "image://qsimage/1/2?x", "image://qsimage/1/2#x",
            "image://qsimage/../2", "image://qsimage/1/%32", "image://QSIMAGE/1/2",
            "image://qsimage/-1/2", "image://qsimage/1/2\n", "image://qsimage/123456789012345678901/1"};
        for (const auto &source : sources) {
            QVERIFY2(fingerprints.fingerprint(source).isEmpty(), qPrintable(source));
            QCOMPARE(fingerprints.error(), "unsupported-source");
        }
        QCOMPARE(provider->calls, 0);
    }
    void unavailableAndNull() {
        QQmlEngine engine;
        CybexOS::ImageFingerprints fingerprints(&engine);
        QVERIFY(fingerprints.fingerprint("image://qsimage/1/2").isEmpty());
        QCOMPARE(fingerprints.error(), "provider-unavailable");
        engine.addImageProvider("qsimage", new Provider);
        QVERIFY(fingerprints.fingerprint("image://qsimage/1/2").isEmpty());
        QCOMPARE(fingerprints.error(), "image-null");
        engine.removeImageProvider("qsimage");
        engine.addImageProvider("qsimage", new Provider(QQuickImageProvider::Texture));
        QVERIFY(fingerprints.fingerprint("image://qsimage/1/2").isEmpty());
        QCOMPARE(fingerprints.error(), "unsupported-provider");
    }
    void dimensionAndStorageBounds() {
        QString error;
        QVERIFY(CybexOS::imageFingerprint(colored(Qt::red, 4097, 1), &error).isEmpty());
        QCOMPARE(error, "image-bounds");
        QVERIFY(CybexOS::imageFingerprint(colored(Qt::red, 2049, 2049), &error).isEmpty());
        QCOMPARE(error, "image-bounds");
        const int stride = CybexOS::ImageByteLimit / 2 + 4;
        QByteArray bytes(stride * 2, char(0));
        QImage padded(reinterpret_cast<uchar *>(bytes.data()), 1, 2, stride, QImage::Format_RGBA8888);
        QVERIFY(!padded.isNull());
        QVERIFY(CybexOS::imageFingerprint(padded, &error).isEmpty());
        QCOMPARE(error, "image-bounds");
    }
    void pixmapProvider() {
        QQmlEngine engine;
        auto *provider = new Provider(QQuickImageProvider::Pixmap);
        provider->images.insert("1/2", colored());
        engine.addImageProvider("qsimage", provider);
        CybexOS::ImageFingerprints fingerprints(&engine);
        QCOMPARE(fingerprints.fingerprint("image://qsimage/1/2"), CybexOS::imageFingerprint(colored()));
    }
    void realQmlSingletonUsesItsEngineProvider() {
        QQmlEngine engine;
        engine.addImportPath(QStringLiteral(TEST_QML_PATH));
        auto *provider = new Provider;
        provider->images.insert("1/2", colored());
        engine.addImageProvider("qsimage", provider);
        QQmlComponent component(&engine);
        component.setData("import QtQml\nimport CybexOS.Images 1.0\nQtObject { property string identity: ImageFingerprints.fingerprint(\"image://qsimage/1/2\") }", QUrl());
        std::unique_ptr<QObject> object(component.create());
        QVERIFY2(object, qPrintable(component.errorString()));
        QCOMPARE(object->property("identity").toString(), CybexOS::imageFingerprint(colored()));
        QCOMPARE(provider->calls, 1);
    }
    void iconIndexThemePrioritySizingAndInherits() {
        QTemporaryDir tmp;
        QVERIFY(tmp.isValid());
        const auto touch = [&](const QString &rel, const QByteArray &data = "x") {
            return writeTestFile(tmp, rel, data);
        };

        QVERIFY(!touch("icons/custom/index.theme", "[Icon Theme]\nName=Custom\nInherits=parenttheme\n").isEmpty());
        const QString customApp = touch("icons/custom/48x48/apps/shared.png");
        const QString parentApp = touch("icons/parenttheme/scalable/apps/inherited.svg");
        QVERIFY(!touch("icons/parenttheme/scalable/apps/shared.svg").isEmpty());
        QVERIFY(!touch("icons/hicolor/16x16/apps/firefox.png").isEmpty());
        const QString hicolorHi = touch("icons/hicolor/128x128/apps/firefox.png");
        const QString hicolorSvg = touch("icons/hicolor/scalable/apps/goa-account-google.svg");
        QVERIFY(!touch("icons/hicolor/48x48/apps/goa-account-google.png").isEmpty());
        const QString symbolicSvg = touch("icons/Adwaita/symbolic/status/wifi-symbolic.svg");
        QVERIFY(!touch("icons/Adwaita/48x48/status/wifi-symbolic.png").isEmpty());
        const QString pixmapIcon = touch("pixmaps/legacy.png");
        QVERIFY(!touch("icons/hicolor/cursors/left_ptr.png").isEmpty());

        // Symlink loop and broken symlink must be ignored safely.
        QVERIFY(symlink(QFile::encodeName(tmp.filePath("icons/hicolor")).constData(),
                        QFile::encodeName(tmp.filePath("icons/hicolor/loop")).constData()) == 0);
        QVERIFY(symlink("/nonexistent/icon.png",
                        QFile::encodeName(tmp.filePath("icons/hicolor/48x48/apps/dangling.png")).constData()) == 0);

        CybexOS::IconScanConfig cfg;
        cfg.iconDirs = {tmp.filePath("icons")};
        cfg.pixmapDirs = {tmp.filePath("pixmaps")};
        cfg.preferredThemes = {"custom"};

        const QHash<QString, QString> index = CybexOS::scanIconDirectories(cfg);
        QCOMPARE(index.value("shared"), QUrl::fromLocalFile(customApp).toString());
        QCOMPARE(index.value("inherited"), QUrl::fromLocalFile(parentApp).toString());
        QCOMPARE(index.value("firefox"), QUrl::fromLocalFile(hicolorHi).toString());
        QCOMPARE(index.value("goa-account-google"), QUrl::fromLocalFile(hicolorSvg).toString());
        QCOMPARE(index.value("wifi-symbolic"), QUrl::fromLocalFile(symbolicSvg).toString());
        QCOMPARE(index.value("legacy"), QUrl::fromLocalFile(pixmapIcon).toString());
        QVERIFY(!index.contains("left_ptr"));
        QVERIFY(!index.contains("dangling"));
    }
    void iconIndexAsyncRefreshAndLookups() {
        QTemporaryDir tmp;
        QVERIFY(tmp.isValid());
        const auto touch = [&](const QString &rel) {
            return writeTestFile(tmp, rel);
        };

        const QString first = touch("icons/hicolor/scalable/apps/alpha.svg");
        const QString absolute = touch("direct/custom.png");

        CybexOS::IconScanConfig cfg;
        cfg.iconDirs = {tmp.filePath("icons")};
        cfg.pixmapDirs = {tmp.filePath("pixmaps")};
        cfg.preferredThemes = {"hicolor"};

        CybexOS::IconIndex index(nullptr, false);
        index.setScanConfigForTesting(cfg);
        QVERIFY(!index.ready());
        QCOMPARE(index.revision(), 0);
        // Absolute paths resolve immediately even before the async scan completes.
        QCOMPARE(index.path(absolute), QUrl::fromLocalFile(absolute).toString());
        QCOMPARE(index.path(QUrl::fromLocalFile(absolute).toString()), QUrl::fromLocalFile(absolute).toString());
        QVERIFY(index.path("/nonexistent/file.png").isEmpty());
        QVERIFY(index.path("../escape").isEmpty());

        QSignalSpy revSpy(&index, &CybexOS::IconIndex::revisionChanged);
        index.refresh();
        QTRY_VERIFY_WITH_TIMEOUT(index.ready(), 5000);
        QCOMPARE(index.revision(), 1);
        QCOMPARE(revSpy.count(), 1);
        QCOMPARE(index.path("alpha"), QUrl::fromLocalFile(first).toString());
        QCOMPARE(index.path("alpha.svg"), QUrl::fromLocalFile(first).toString());
        QVERIFY(index.path("missing-app").isEmpty());

        // Adding a new app icon and refreshing bumps revision once and resolves it.
        const QString added = touch("icons/hicolor/64x64/apps/beta.png");
        index.refresh();
        QTRY_COMPARE_WITH_TIMEOUT(index.revision(), 2, 5000);
        QCOMPARE(index.path("beta"), QUrl::fromLocalFile(added).toString());

        // Refreshing with no changes does not spuriously bump revision.
        index.refresh();
        QTest::qWait(150);
        QCOMPARE(index.revision(), 2);
    }
    void realQmlIconIndexSingletonWorks() {
        QQmlEngine engine;
        engine.addImportPath(QStringLiteral(TEST_QML_PATH));
        QQmlComponent component(&engine);
        component.setData("import QtQml\nimport CybexOS.Images 1.0\nQtObject { property bool ready: IconIndex.ready; property int rev: IconIndex.revision; function lookup(n) { return IconIndex.path(n); } }", QUrl());
        std::unique_ptr<QObject> object(component.create());
        QVERIFY2(object, qPrintable(component.errorString()));
        QTRY_VERIFY_WITH_TIMEOUT(object->property("ready").toBool(), 5000);
        QVERIFY(object->property("rev").toInt() >= 1);
    }
};

int main(int argc, char **argv) {
    QGuiApplication app(argc, argv);
    FingerprintTests tests;
    return QTest::qExec(&tests, argc, argv);
}
#include "tests.moc"
