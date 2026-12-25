#pragma once
#include <QRegularExpression>
#include <QString>
#include <QStringList>

// Subtitles made for people who do not hear also tell the sounds and who is
// speaking: "[porta a bater]", "(risos)", "JOÃO: Vamos". This leaves only
// what is said.
namespace SubClean {

// The text of one cue ("" when there was nothing else in it).
inline QString text(const QString &original)
{
    static const QRegularExpression sounds(QStringLiteral("[ \\t]*(?:\\[[^\\[\\]]*\\]|\\([^()]*\\)|\\x{FF08}[^\\x{FF08}\\x{FF09}]*\\x{FF09})"));
    // (In capitals and at the beginning of a line: "Ele disse: vem" stays.)
    static const QRegularExpression speaker(
        QStringLiteral("^((?:<[^>\\n]*>|\\{[^}\\n]*\\}|[-\\x{2013}\\x{2014} \\t])*)\\p{Lu}[\\p{Lu}\\p{N} .'\\x{2019}&/#-]{1,30}:(?=[ \\t<\\n]|$)[ \\t]*"),
        QRegularExpression::MultilineOption);
    static const QRegularExpression tag(QStringLiteral("<[^>\\n]*>|\\{[^}\\n]*\\}"));
    static const QRegularExpression nothing(QStringLiteral("^[-\\x{2013}\\x{2014}\\x{2669}-\\x{266C}#*\\s]*$"));

    QString t = original;
    t.remove(sounds).replace(speaker, QStringLiteral("\\1"));
    if (t == original)
        return original;
    QStringList out;
    QString tags;           // of a line that goes, for the next one
    for (const QString &line : t.split(QLatin1Char('\n'))) {
        if (nothing.match(QString(line).remove(tag)).hasMatch()) {
            for (auto it = tag.globalMatch(line); it.hasNext();)
                tags += it.next().captured();
            continue;
        }
        out << tags + line.trimmed();
        tags.clear();
    }
    return out.isEmpty() ? QString() : out.join(QLatin1Char('\n')) + tags;
}

// A whole .srt or .vtt.
inline QString file(QString all)
{
    all.replace(QLatin1String("\r\n"), QLatin1String("\n")).replace(QLatin1Char('\r'), QLatin1Char('\n'));
    static const QRegularExpression gap(QStringLiteral("\\n[ \\t]*\\n+"));
    QStringList out;
    for (const QString &block : all.split(gap, Qt::SkipEmptyParts)) {
        const qsizetype arrow = block.indexOf(QLatin1String("-->"));
        const qsizetype body = arrow < 0 ? -1 : block.indexOf(QLatin1Char('\n'), arrow);
        if (body < 0) {
            out << block;
            continue;
        }
        const QString left = text(block.mid(body + 1).trimmed());
        if (!left.isEmpty())
            out << block.left(body + 1) + left;
    }
    return out.join(QLatin1String("\n\n")) + QLatin1Char('\n');
}

}
