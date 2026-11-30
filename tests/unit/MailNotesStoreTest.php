<?php

declare(strict_types=1);

use PHPUnit\Framework\TestCase;

final class MailNotesStoreTest extends TestCase
{
    private const HOSTILE_MBOX = "INBOX' OR '1'='1";
    private const HOSTILE_NOTE = "x'); DROP TABLE users; --";

    public function testGetReturnsTheNoteOfTheCurrentUserOnly(): void
    {
        $db    = new FakeDb([['rows' => [['note' => 'Rappeler Bob']]]]);
        $store = new mail_notes_store($db);

        self::assertSame('Rappeler Bob', $store->get(7, 'INBOX', 42));
        self::assertStringContainsString('user_id = ?', $db->queries[0]['sql']);
        self::assertSame([7, 'INBOX', 42], $db->queries[0]['params']);
    }

    public function testGetReturnsNullWhenThereIsNoNote(): void
    {
        $store = new mail_notes_store(new FakeDb([['rows' => []]]));

        self::assertNull($store->get(7, 'INBOX', 42));
    }

    public function testSaveUpdatesAnExistingNoteWithoutInserting(): void
    {
        $db    = new FakeDb([['affected' => 1]]);
        $store = new mail_notes_store($db);

        self::assertTrue($store->save(7, 'INBOX', 42, 'nouvelle note'));
        self::assertCount(1, $db->queries);
        self::assertStringStartsWith('UPDATE', $db->queries[0]['sql']);
    }

    public function testSaveInsertsWhenNoNoteExistsYet(): void
    {
        $db    = new FakeDb([['affected' => 0], ['affected' => 1]]);
        $store = new mail_notes_store($db);

        self::assertTrue($store->save(7, 'INBOX', 42, 'première note'));
        self::assertCount(2, $db->queries);
        self::assertStringStartsWith('INSERT', $db->queries[1]['sql']);
        self::assertSame([7, 'INBOX', 42, 'première note'], $db->queries[1]['params']);
    }

    public function testDeleteIsScopedToTheUserAndMessage(): void
    {
        $db    = new FakeDb([['affected' => 1]]);
        $store = new mail_notes_store($db);

        self::assertTrue($store->delete(7, 'INBOX', 42));
        self::assertStringContainsString('WHERE user_id = ? AND mbox = ? AND uid = ?', $db->queries[0]['sql']);
    }

    /**
     * Garde-fou contre le scénario S1 : si quelqu'un concatène une valeur dans le SQL,
     * ce test échoue en plus de Semgrep.
     */
    public function testUserInputIsNeverConcatenatedIntoSql(): void
    {
        $db    = new FakeDb([['rows' => []], ['affected' => 0], ['affected' => 1], ['affected' => 1]]);
        $store = new mail_notes_store($db);

        $store->get(7, self::HOSTILE_MBOX, 42);
        $store->save(7, self::HOSTILE_MBOX, 42, self::HOSTILE_NOTE);
        $store->delete(7, self::HOSTILE_MBOX, 42);

        self::assertCount(4, $db->queries);

        foreach ($db->queries as $query) {
            self::assertStringNotContainsString(self::HOSTILE_MBOX, $query['sql']);
            self::assertStringNotContainsString(self::HOSTILE_NOTE, $query['sql']);
            self::assertContains(self::HOSTILE_MBOX, $query['params']);
        }
    }
}
