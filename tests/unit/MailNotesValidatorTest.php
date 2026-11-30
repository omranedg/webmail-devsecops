<?php

declare(strict_types=1);

use PHPUnit\Framework\TestCase;

final class MailNotesValidatorTest extends TestCase
{
    public function testUidAcceptsValidImapUids(): void
    {
        self::assertSame(1, mail_notes_validator::uid('1'));
        self::assertSame(42, mail_notes_validator::uid('42'));
        self::assertSame(42, mail_notes_validator::uid(42));
        self::assertSame(4294967295, mail_notes_validator::uid('4294967295'));
    }

    public function testUidRejectsInjectionAttemptsAndOutOfRangeValues(): void
    {
        $invalid = ['', '0', '-1', '00042', ' 42', '42 ', '42abc', '1 OR 1=1', "1;DROP TABLE users", '4294967296', '1e3'];

        foreach ($invalid as $value) {
            self::assertNull(mail_notes_validator::uid($value), 'accepté à tort : ' . var_export($value, true));
        }

        self::assertNull(mail_notes_validator::uid(null));
        self::assertNull(mail_notes_validator::uid(['1']));
        self::assertNull(mail_notes_validator::uid(1.5));
    }

    public function testMailboxAcceptsRealFolderNames(): void
    {
        self::assertSame('INBOX', mail_notes_validator::mailbox('INBOX'));
        self::assertSame('Archives/2026', mail_notes_validator::mailbox('Archives/2026'));
        self::assertSame('&AOk-l&AOk-ments', mail_notes_validator::mailbox('&AOk-l&AOk-ments'));
    }

    public function testMailboxRejectsEmptyOversizedAndControlCharacters(): void
    {
        self::assertNull(mail_notes_validator::mailbox(''));
        self::assertNull(mail_notes_validator::mailbox(str_repeat('a', mail_notes_validator::MAX_MBOX_BYTES + 1)));
        self::assertNull(mail_notes_validator::mailbox("INBOX\r\nX-Injected: 1"));
        self::assertNull(mail_notes_validator::mailbox("INBOX\0"));
        self::assertNull(mail_notes_validator::mailbox(null));
    }

    public function testNoteIsTrimmedAndKeepsHtmlAsPlainText(): void
    {
        self::assertSame('Rappeler Bob', mail_notes_validator::note("  Rappeler Bob \n"));
        // Le texte est conservé tel quel : l'échappement se fait à l'affichage (rcube::Q)
        self::assertSame('<b>a < b</b>', mail_notes_validator::note('<b>a < b</b>'));
        self::assertSame('sansnul', mail_notes_validator::note("sans\0nul"));
    }

    public function testEmptyNoteMeansDeletion(): void
    {
        self::assertSame('', mail_notes_validator::note(''));
        self::assertSame('', mail_notes_validator::note("   \n "));
    }

    public function testNoteRejectsOversizedInvalidUtf8AndNonStrings(): void
    {
        $max = mail_notes_validator::MAX_LENGTH;

        self::assertSame(str_repeat('é', $max), mail_notes_validator::note(str_repeat('é', $max)));
        self::assertNull(mail_notes_validator::note(str_repeat('é', $max + 1)));
        self::assertNull(mail_notes_validator::note("\xC3\x28"));
        self::assertNull(mail_notes_validator::note(['note']));
        self::assertNull(mail_notes_validator::note(null));
    }
}
