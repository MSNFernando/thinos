// ThinOS.Power (power.h)
#include "power.h"

#include <QCoreApplication>
#include <QEvent>
#include <QGuiApplication>
#include <QScreen>
#include <qpa/qplatformscreen.h>

IdleMonitor::IdleMonitor(QObject *parent) : QObject(parent)
{
    m_since.start();
    QCoreApplication::instance()->installEventFilter(this);
    m_timer.setInterval(1000);
    connect(&m_timer, &QTimer::timeout, this, &IdleMonitor::tick);
    m_timer.start();
}

IdleMonitor::~IdleMonitor()
{
    if (QCoreApplication::instance())
        QCoreApplication::instance()->removeEventFilter(this);
}

void IdleMonitor::reset()
{
    m_since.restart();
    if (m_seconds != 0) {
        m_seconds = 0;
        emit idleSecondsChanged();
    }
}

bool IdleMonitor::eventFilter(QObject *watched, QEvent *event)
{
    switch (event->type()) {
    case QEvent::KeyPress:
    case QEvent::MouseButtonPress:
    case QEvent::MouseMove:
    case QEvent::Wheel:
    case QEvent::TouchBegin:
    case QEvent::TouchUpdate:
    case QEvent::TabletPress:
        if (m_since.elapsed() >= 1000)
            emit activity();
        reset();
        break;
    default:
        break;
    }
    return QObject::eventFilter(watched, event);
}

void IdleMonitor::tick()
{
    const int seconds = int(m_since.elapsed() / 1000);
    if (seconds != m_seconds) {
        m_seconds = seconds;
        emit idleSecondsChanged();
    }
}

void ScreenPower::setOn(bool on)
{
    if (on == m_on)
        return;
    m_on = on;
    const auto state = on ? QPlatformScreen::PowerStateOn : QPlatformScreen::PowerStateOff;
    for (QScreen *screen : QGuiApplication::screens()) {
        if (QPlatformScreen *platform = screen->handle())
            platform->setPowerState(state);
    }
    emit onChanged();
}
