<?php

declare(strict_types=1);

namespace Tests\Unit\Upgrade;

use app\service\upgrade\SimpleSqlMigrationService;
use PDO;
use PHPUnit\Framework\TestCase;
use RuntimeException;

final class SimpleSqlMigrationServiceTest extends TestCase
{
    private const JOB_ID = '11111111-1111-4111-8111-111111111111';
    private const OTHER_JOB_ID = '22222222-2222-4222-8222-222222222222';
    private const MIGRATION_ID = '202607140001';

    private string $root;
    private PDO $pdo;

    protected function setUp(): void
    {
        parent::setUp();
        $this->root = sys_get_temp_dir() . '/mallbase-simple-migration-' . bin2hex(random_bytes(8));
        mkdir($this->root . '/run', 0770, true);
        mkdir($this->root . '/staging/' . self::JOB_ID . '/migrations', 0770, true);
        $this->pdo = new PDO('sqlite::memory:');
        $this->pdo->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
    }

    protected function tearDown(): void
    {
        $this->removeTree($this->root);
        parent::tearDown();
    }

    public function testProductionServiceExists(): void
    {
        self::assertTrue(
            class_exists(SimpleSqlMigrationService::class),
            'SimpleSqlMigrationService production class is missing',
        );
    }

    public function testExecutesCheckpointedStatementsAndReplaysCompletedResult(): void
    {
        $up = "CREATE TABLE IF NOT EXISTS demo (id INTEGER PRIMARY KEY)\n"
            . "-- mallbase:statement-breakpoint\n"
            . 'CREATE INDEX IF NOT EXISTS idx_demo_id ON demo(id)';
        $down = 'DROP TABLE IF EXISTS demo';
        $this->writeMigrationPair($up, $down);
        $service = $this->service();

        $first = $service->executePair(
            self::JOB_ID,
            self::MIGRATION_ID,
            '1.2.0',
            $this->descriptor('up', $up),
            $this->descriptor('down', $down),
        );
        $second = $service->executePair(
            self::JOB_ID,
            self::MIGRATION_ID,
            '1.2.0',
            $this->descriptor('up', $up),
            $this->descriptor('down', $down),
        );

        self::assertSame($first, $second);
        self::assertSame('completed', $first['state']);
        self::assertSame(2, $first['statement_count']);
        self::assertSame(2, $first['next_statement']);
        self::assertFileExists($this->root . '/run/simple-migrations.lock');
        $checkpoint = json_decode(
            (string) file_get_contents($this->root . '/run/simple-migrations.json'),
            true,
            32,
            JSON_THROW_ON_ERROR,
        );
        self::assertSame('completed', $checkpoint['migrations'][0]['state'] ?? null);
        self::assertSame(1, (int) $this->pdo->query("SELECT COUNT(*) FROM sqlite_master WHERE name='demo'")->fetchColumn());
    }

    public function testValidatesTheRollbackPairBeforeExecutingUpSql(): void
    {
        $up = 'CREATE TABLE pair_demo (id INTEGER PRIMARY KEY)';
        $down = 'DROP TABLE pair_demo';
        $this->writeMigrationPair($up, $down);
        $service = $this->service();

        try {
            $service->executePair(
                self::JOB_ID,
                self::MIGRATION_ID,
                '1.2.0',
                $this->descriptor('up', $up),
                [...$this->descriptor('down', $down), 'size' => strlen($down) + 1],
            );
            self::fail('invalid rollback descriptor was accepted');
        } catch (RuntimeException $exception) {
            self::assertSame('SIMPLE_MIGRATION_INPUT_INVALID', $exception->getMessage());
        }
        self::assertSame(
            0,
            (int) $this->pdo->query("SELECT COUNT(*) FROM sqlite_master WHERE name='pair_demo'")->fetchColumn(),
        );

        $result = $service->executePair(
            self::JOB_ID,
            self::MIGRATION_ID,
            '1.2.0',
            $this->descriptor('up', $up),
            $this->descriptor('down', $down),
        );

        self::assertSame('completed', $result['state']);
        self::assertSame(
            1,
            (int) $this->pdo->query("SELECT COUNT(*) FROM sqlite_master WHERE name='pair_demo'")->fetchColumn(),
        );
    }

    public function testRejectsPathHashAndForbiddenStatementBeforeExecution(): void
    {
        $up = 'CREATE TABLE forbidden (id INTEGER PRIMARY KEY)';
        $down = 'DROP TABLE forbidden';
        $this->writeMigrationPair($up, $down);
        $service = $this->service();

        $invalidPath = $this->descriptor('up', $up);
        $invalidPath['path'] = 'migrations/other/up.sql';
        $invalidHash = $this->descriptor('up', $up);
        $invalidHash['sha256'] = str_repeat('0', 64);
        foreach ([$invalidPath, $invalidHash] as $descriptor) {
            $this->assertFailure(fn() => $service->executePair(
                self::JOB_ID,
                self::MIGRATION_ID,
                '1.2.0',
                $descriptor,
                $this->descriptor('down', $down),
            ));
        }

        $forbidden = 'BEGIN';
        $this->writeMigrationPair($forbidden, $down);
        $this->assertFailure(fn() => $service->executePair(
            self::JOB_ID,
            self::MIGRATION_ID,
            '1.2.0',
            $this->descriptor('up', $forbidden),
            $this->descriptor('down', $down),
        ));
        self::assertSame(0, (int) $this->pdo->query("SELECT COUNT(*) FROM sqlite_master WHERE name='forbidden'")->fetchColumn());
    }

    public function testRejectsMigrationIdentityOutsideTheReleaseContract(): void
    {
        $service = $this->service();

        foreach (['demo', '0202607140001', '20260714001', '202607140001x'] as $migrationId) {
            $this->assertFailure(fn() => $service->executePair(
                self::JOB_ID,
                $migrationId,
                '1.2.0',
                [],
                [],
            ));
        }
    }

    public function testForgetJobRemovesOnlyItsMigrationCheckpointsAndIsIdempotent(): void
    {
        $up = 'CREATE TABLE IF NOT EXISTS demo (id INTEGER PRIMARY KEY)';
        $down = 'DROP TABLE IF EXISTS demo';
        $this->writeMigrationPair($up, $down);
        $this->writeMigrationPair($up, $down, self::OTHER_JOB_ID);
        $service = $this->service();
        foreach ([self::JOB_ID, self::OTHER_JOB_ID] as $jobId) {
            $service->executePair(
                $jobId,
                self::MIGRATION_ID,
                '1.2.0',
                $this->descriptor('up', $up, $jobId),
                $this->descriptor('down', $down, $jobId),
            );
        }

        $service->forgetJob(self::JOB_ID);
        $service->forgetJob(self::JOB_ID);

        $checkpoint = json_decode(
            (string) file_get_contents($this->root . '/run/simple-migrations.json'),
            true,
            32,
            JSON_THROW_ON_ERROR,
        );
        self::assertSame([self::OTHER_JOB_ID], array_column($checkpoint['migrations'], 'job_id'));
    }

    private function service(): SimpleSqlMigrationService
    {
        return new SimpleSqlMigrationService($this->root, fn(): PDO => $this->pdo);
    }

    private function writeMigrationPair(
        string $up,
        string $down,
        string $jobId = self::JOB_ID,
    ): void
    {
        $directory = $this->root . '/staging/' . $jobId
            . '/migrations/' . self::MIGRATION_ID;
        if (!is_dir($directory)) {
            mkdir($directory, 0770, true);
        }
        file_put_contents($directory . '/up.sql', $up);
        file_put_contents($directory . '/down.sql', $down);
    }

    /** @return array{path:string,staging_path:string,sha256:string,size:int} */
    private function descriptor(
        string $direction,
        string $sql,
        string $jobId = self::JOB_ID,
    ): array
    {
        $path = 'migrations/' . self::MIGRATION_ID . '/' . $direction . '.sql';

        return [
            'path' => $path,
            'staging_path' => 'upgrade/staging/' . $jobId . '/' . $path,
            'sha256' => hash('sha256', $sql),
            'size' => strlen($sql),
        ];
    }

    private function assertFailure(callable $callback): void
    {
        try {
            $callback();
            self::fail('invalid migration input was accepted');
        } catch (RuntimeException $exception) {
            self::assertStringStartsWith('SIMPLE_MIGRATION_', $exception->getMessage());
        }
    }

    private function removeTree(string $path): void
    {
        if (is_file($path) || is_link($path)) {
            @unlink($path);

            return;
        }
        foreach (is_dir($path) ? (scandir($path) ?: []) : [] as $entry) {
            if ($entry !== '.' && $entry !== '..') {
                $this->removeTree($path . '/' . $entry);
            }
        }
        @rmdir($path);
    }
}
