<?php

namespace Tests\Feature;

use App\Support\BackupSettings;
use Illuminate\Support\Facades\Artisan;
use Tests\TestCase;

class PortableOperationsTest extends TestCase
{
    public function test_backup_settings_file_structure_and_defaults(): void
    {
        $settings = BackupSettings::get();

        $this->assertArrayHasKey('extra_destination_path', $settings);
        $this->assertArrayHasKey('last_test_status', $settings);
        $this->assertArrayHasKey('last_copy_status', $settings);
    }

    public function test_copy_extra_command_rejects_missing_source(): void
    {
        $exitCode = Artisan::call('backup:copy-extra', [
            'source' => 'c:/caminho/inexistente/arquivo.sql',
            'destination' => 'c:/caminho/destino',
        ]);

        $this->assertSame(1, $exitCode);
    }

    public function test_copy_extra_command_performs_atomic_copy_with_sha256_match(): void
    {
        $sourceDir = storage_path('framework/testing');
        if (! is_dir($sourceDir)) {
            mkdir($sourceDir, 0755, true);
        }

        $sourceFile = $sourceDir.'/test_backup_source.sql';
        file_put_contents($sourceFile, '-- TEST SQL DUMP INTEGRITY --');

        $destDir = $sourceDir.'/test_dest_dir';
        if (! is_dir($destDir)) {
            mkdir($destDir, 0755, true);
        }

        $exitCode = Artisan::call('backup:copy-extra', [
            'source' => $sourceFile,
            'destination' => $destDir,
            '--job-id' => 'test_job_123',
        ]);

        $this->assertSame(0, $exitCode);

        $destFile = $destDir.'/test_backup_source.sql';
        $this->assertFileExists($destFile);
        $this->assertSame(hash_file('sha256', $sourceFile), hash_file('sha256', $destFile));

        @unlink($sourceFile);
        @unlink($destFile);
        @rmdir($destDir);
    }

    public function test_copy_to_extra_destination_helper_performs_atomic_sha256_transfer(): void
    {
        $sourceDir = storage_path('framework/testing');
        if (! is_dir($sourceDir)) {
            mkdir($sourceDir, 0755, true);
        }

        $sourceFile = $sourceDir.'/test_helper_source.sql';
        file_put_contents($sourceFile, '-- TEST HELPER TRANSFER CONTENT --');

        $destDir = $sourceDir.'/test_helper_dest';
        BackupSettings::save(['extra_destination_path' => $destDir]);

        $result = BackupSettings::copyToExtraDestination($sourceFile);

        $this->assertTrue($result['success']);
        $this->assertFileExists($destDir.'/test_helper_source.sql');
        $this->assertSame(
            hash_file('sha256', $sourceFile),
            hash_file('sha256', $destDir.'/test_helper_source.sql')
        );

        @unlink($sourceFile);
        @unlink($destDir.'/test_helper_source.sql');
        @rmdir($destDir);
        BackupSettings::save(['extra_destination_path' => '']);
    }
}
