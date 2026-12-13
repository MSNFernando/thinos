// ThinOS.Power (CMakeLists.txt): idle time and screen power for the shell.
#pragma once

#include <QElapsedTimer>
#include <QObject>
#include <QQmlEngine>
#include <QTimer>

// Seconds since the last keyboard, mouse or touch input. It watches the whole application's events, so input that
// goes on to an app window (a browser, a remote desktop) counts too.
class IdleMonitor : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(int idleSeconds READ idleSeconds NOTIFY idleSecondsChanged)

public:
    explicit IdleMonitor(QObject *parent = nullptr);
    ~IdleMonitor() override;
    int idleSeconds() const { return m_seconds; }
    // Counts as activity (for example after the screen is switched back on)
    Q_INVOKABLE void reset();

signals:
    void idleSecondsChanged();
    // Input after at least a second without any
    void activity();

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    void tick();
    QElapsedTimer m_since;
    QTimer m_timer;
    int m_seconds = 0;
};

// The display's power: off sends monitors to standby (and turns a laptop's panel off); on wakes them.
class ScreenPower : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(bool on READ isOn WRITE setOn NOTIFY onChanged)

public:
    explicit ScreenPower(QObject *parent = nullptr) : QObject(parent) {}
    bool isOn() const { return m_on; }
    void setOn(bool on);

signals:
    void onChanged();

private:
    bool m_on = true;
};
