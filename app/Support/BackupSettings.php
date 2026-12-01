<?php

namespace App\Support;

use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Log;
use Illuminate\Support\Facades\Process;
use Throwable;

class BackupSettings
{
    protected static function filePath(): string
    {
        return storage_path('app/backup-settings.json');
    }

    protected static function passwordStatusPath(): string
    {
        return storage_path('app/backup-password-status.json');
    }

    /**
     * Retorna o caminho da pasta de backup local padrão.
     */
    public static function effectiveBackupPath(): string
    {
        return (string) config('backup.path', base_path('backups'));
    }

    public static function hashPassword(string $plainPassword): string
    {
        return hash('sha256', $plainPassword);
    }

    public static function isRestorePasswordConfigured(): bool
    {
        $hash = strtolower(trim((string) config('backup.restore_password_hash', '')));

        return (bool) preg_match('/^[a-f0-9]{64}$/', $hash);
    }

    public static function verifyRestorePassword(string $plainPassword): bool
    {
        if (! self::isRestorePasswordConfigured()) {
            return false;
        }

        $expectedHash = strtolower(trim((string) config('backup.restore_password_hash', '')));
        $actualHash = self::hashPassword($plainPassword);

        return hash_equals($expectedHash, $actualHash);
    }

    /**
     * @return array{updated_at: ?string, updated_by: ?string, action: ?string}|null
     */
    public static function getPasswordStatus(): ?array
    {
        $path = self::passwordStatusPath();
        if (! is_file($path)) {
            return null;
        }

        try {
            $data = json_decode((string) file_get_contents($path), true);

            return is_array($data) ? $data : null;
        } catch (Throwable) {
            return null;
        }
    }

    public static function recordPasswordChange(string $action, ?string $actor = null): void
    {
        $tz = (string) config('app.timezone', 'America/Sao_Paulo');
        $now = Carbon::now($tz)->format('d/m/Y \à\s H:i');
        $user = $actor ?: ((string) (getenv('USERNAME') ?: get_current_user() ?: 'sistema'));

        $payload = [
            'updated_at' => $now,
            'updated_by' => $user,
            'action' => $action,
        ];

        $path = self::passwordStatusPath();
        $dir = dirname($path);
        if (! is_dir($dir)) {
            @mkdir($dir, 0755, true);
        }

        $tmp = $path.'.tmp.'.uniqid();
        $json = json_encode($payload, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
        if ($json !== false && file_put_contents($tmp, $json) !== false) {
            @rename($tmp, $path);
        }

        Log::warning('Senha de restauração de backup alterada/redefinida.', [
            'action' => $action,
            'windows_user' => $user,
            'timestamp' => $now,
        ]);
    }

    public static function persistNewRestorePasswordHash(string $newPlainPassword, string $action = 'alterada', ?string $actor = null, ?string $envPath = null): string
    {
        $hash = self::hashPassword($newPlainPassword);
        config()->set('backup.restore_password_hash', $hash);

        $targetEnv = $envPath ?? base_path('.env');
        if (is_file($targetEnv) && is_writable($targetEnv)) {
            $content = (string) file_get_contents($targetEnv);
            $pattern = '/^[ \t]*#?[ \t]*BACKUP_RESTORE_PASSWORD_HASH=.*$/m';
            $replacement = "BACKUP_RESTORE_PASSWORD_HASH={$hash}";

            if (preg_match($pattern, $content)) {
                $content = (string) preg_replace($pattern, $replacement, $content, 1);
            } else {
                $content = rtrim($content)."\n{$replacement}\n";
            }

            // Remover eventual chave legada em texto puro caso exista
            $content = (string) preg_replace('/^[ \t]*BACKUP_RESTORE_PASSWORD=.*\r?\n?/m', '', $content);

            file_put_contents($targetEnv, $content);
        }

        self::recordPasswordChange($action, $actor);

        return $hash;
    }

    /**
     * Consulta ou registra a tarefa agendada no Windows Task Scheduler.
     *
     * @return array{success: bool, active: bool, schedule_time: string, next_run: ?string, message: string}
     */
    public static function activateSchedule(string $time = '20:00'): array
    {
        if (! preg_match('/^(?:[01]\d|2[0-3]):[0-5]\d$/', $time)) {
            return [
                'success' => false,
                'active' => false,
                'schedule_time' => '20:00',
                'next_run' => null,
                'message' => 'Horário inválido. Informe no formato HH:MM (ex: 20:00).',
            ];
        }

        try {
            $script = base_path('scripts/agendar-backup.ps1');
            $projectDir = base_path();

            $result = Process::timeout(15)
                ->env(BackupRunner::systemEnvironment())
                ->run([
                    'powershell.exe',
                    '-NoProfile',
                    '-ExecutionPolicy', 'Bypass',
                    '-File', $script,
                    '-Horario', $time,
                    '-ProjectDir', $projectDir,
                ]);

            if (! $result->successful()) {
                $err = trim($result->errorOutput() ?: $result->output());

                return [
                    'success' => false,
                    'active' => false,
                    'schedule_time' => $time,
                    'next_run' => null,
                    'message' => 'Falha ao registrar agendamento no Windows: '.($err ?: 'Permissão negada.'),
                ];
            }

            self::save([
                'schedule_time' => $time,
                'schedule_active' => true,
            ]);

            return [
                'success' => true,
                'active' => true,
                'schedule_time' => $time,
                'next_run' => "Diariamente às {$time} (executa ao ligar o PC se estiver desligado no horário)",
                'message' => "Agendamento diário ativado com sucesso para as {$time}!",
            ];
        } catch (Throwable $e) {
            return [
                'success' => false,
                'active' => false,
                'schedule_time' => $time,
                'next_run' => null,
                'message' => 'Erro ao configurar agendamento: '.$e->getMessage(),
            ];
        }
    }

    /**
     * Remove a tarefa agendada do Windows Task Scheduler.
     *
     * @return array{success: bool, message: string}
     */
    public static function removeSchedule(): array
    {
        try {
            $script = base_path('scripts/remover-agendamento.ps1');

            $result = Process::timeout(15)
                ->env(BackupRunner::systemEnvironment())
                ->run([
                    'powershell.exe',
                    '-NoProfile',
                    '-ExecutionPolicy', 'Bypass',
                    '-File', $script,
                ]);

            self::save([
                'schedule_active' => false,
            ]);

            if (! $result->successful()) {
                $err = trim($result->errorOutput() ?: $result->output());

                return [
                    'success' => false,
                    'message' => 'Falha ao remover agendamento: '.($err ?: 'Erro desconhecido.'),
                ];
            }

            return [
                'success' => true,
                'message' => 'Agendamento diário removido com sucesso.',
            ];
        } catch (Throwable $e) {
            return [
                'success' => false,
                'message' => 'Erro ao remover agendamento: '.$e->getMessage(),
            ];
        }
    }

    /**
     * @return array{
     *     primary_backup_path: ?string,
     *     schedule_time: string,
     *     schedule_active: bool,
     *     extra_destination_path: ?string,
     *     last_test_at: ?string,
     *     last_test_status: ?string,
     *     last_test_message: ?string,
     *     last_copy_at: ?string,
     *     last_copy_status: ?string,
     *     last_copy_message: ?string
     * }
     */
    public static function get(): array
    {
        $defaults = [
            'primary_backup_path' => null,
            'schedule_time' => '20:00',
            'schedule_active' => false,
            'extra_destination_path' => null,
            'last_test_at' => null,
            'last_test_status' => null,
            'last_test_message' => null,
            'last_copy_at' => null,
            'last_copy_status' => null,
            'last_copy_message' => null,
        ];

        $path = self::filePath();
        if (! is_file($path)) {
            return $defaults;
        }

        try {
            $content = (string) file_get_contents($path);
            $data = json_decode($content, true);
            if (! is_array($data)) {
                return $defaults;
            }

            return array_merge($defaults, $data);
        } catch (Throwable) {
            return $defaults;
        }
    }

    /**
     * @param  array<string, mixed>  $data
     */
    public static function save(array $data): bool
    {
        $current = self::get();
        $updated = array_merge($current, $data);

        $dir = dirname(self::filePath());
        if (! is_dir($dir)) {
            @mkdir($dir, 0755, true);
        }

        $tmpFile = self::filePath().'.tmp.'.uniqid();
        $json = json_encode($updated, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);

        if ($json === false) {
            return false;
        }

        if (file_put_contents($tmpFile, $json) === false) {
            return false;
        }

        return @rename($tmpFile, self::filePath());
    }

    /**
     * @return array{success: bool, message: string}
     */
    public static function testDestination(?string $destination = null): array
    {
        $path = trim((string) ($destination ?? self::get()['extra_destination_path']));

        if ($path === '') {
            $msg = 'Nenhum caminho de destino informado.';
            self::save([
                'last_test_at' => Carbon::now(config('app.timezone'))->format('d/m/Y H:i'),
                'last_test_status' => 'error',
                'last_test_message' => $msg,
            ]);

            return ['success' => false, 'message' => $msg];
        }

        try {
            if (! is_dir($path)) {
                @mkdir($path, 0755, true);
            }

            if (! is_dir($path)) {
                $msg = 'Falha ao acessar destino: a pasta não existe e não pôde ser criada.';
                self::save([
                    'last_test_at' => Carbon::now(config('app.timezone'))->format('d/m/Y H:i'),
                    'last_test_status' => 'error',
                    'last_test_message' => $msg,
                ]);

                return ['success' => false, 'message' => $msg];
            }

            $tmpFile = rtrim($path, '/\\').DIRECTORY_SEPARATOR.'.sg_test_'.uniqid().'.tmp';
            if (@file_put_contents($tmpFile, 'test') === false) {
                $msg = 'Destino acessível, mas sem permissão de escrita de arquivos.';
                self::save([
                    'last_test_at' => Carbon::now(config('app.timezone'))->format('d/m/Y H:i'),
                    'last_test_status' => 'error',
                    'last_test_message' => $msg,
                ]);

                return ['success' => false, 'message' => $msg];
            }

            @unlink($tmpFile);

            $msg = 'Destino acessível e com permissão de escrita confirmada.';
            self::save([
                'last_test_at' => Carbon::now(config('app.timezone'))->format('d/m/Y H:i'),
                'last_test_status' => 'ok',
                'last_test_message' => $msg,
            ]);

            return ['success' => true, 'message' => $msg];
        } catch (Throwable $e) {
            $msg = 'Erro inesperado ao testar destino: '.$e->getMessage();
            self::save([
                'last_test_at' => Carbon::now(config('app.timezone'))->format('d/m/Y H:i'),
                'last_test_status' => 'error',
                'last_test_message' => $msg,
            ]);

            return ['success' => false, 'message' => $msg];
        }
    }

    /**
     * Registra o resultado da cópia para o destino extra.
     */
    public static function recordCopyResult(bool $success, string $message, string $sourceFile, ?string $destinationFile): void
    {
        self::save([
            'last_copy_at' => Carbon::now(config('app.timezone'))->format('d/m/Y H:i'),
            'last_copy_status' => $success ? 'ok' : 'error',
            'last_copy_message' => $message,
            'last_copy_source' => basename($sourceFile),
            'last_copy_destination' => $destinationFile ? basename($destinationFile) : null,
        ]);
    }

    /**
     * @return array{success: bool, message: string}
     */
    public static function copyToExtraDestination(string $sourceFile): array
    {
        $settings = self::get();
        $dest = trim((string) $settings['extra_destination_path']);

        if ($dest === '') {
            return ['success' => true, 'message' => 'Nenhum destino extra configurado.'];
        }

        if (! is_file($sourceFile)) {
            $msg = 'Arquivo de origem para cópia não encontrado.';
            self::recordCopyResult(false, $msg, $sourceFile, null);

            return ['success' => false, 'message' => $msg];
        }

        try {
            if (! is_dir($dest)) {
                @mkdir($dest, 0755, true);
            }

            if (! is_dir($dest)) {
                $msg = 'Falha ao acessar destino: a pasta não existe e não pôde ser criada.';
                self::recordCopyResult(false, $msg, $sourceFile, null);

                return ['success' => false, 'message' => $msg];
            }

            $sourceBasename = basename($sourceFile);
            $jobId = uniqid('sync_', true);
            $tmpFilename = '.sg_part_'.preg_replace('/[^a-zA-Z0-9_\-]/', '_', $jobId).'.tmp';
            $tmpTarget = rtrim($dest, '/\\').DIRECTORY_SEPARATOR.$tmpFilename;
            $finalTarget = rtrim($dest, '/\\').DIRECTORY_SEPARATOR.$sourceBasename;

            // 1. Lock compartilhado de leitura na origem
            $sourceHandle = @fopen($sourceFile, 'rb');
            if (! $sourceHandle) {
                $msg = 'Não foi possível obter acesso exclusivo de leitura no arquivo de origem.';
                self::recordCopyResult(false, $msg, $sourceFile, null);

                return ['success' => false, 'message' => $msg];
            }

            flock($sourceHandle, LOCK_SH);
            $initialSourceSize = filesize($sourceFile);
            $initialSourceHash = hash_file('sha256', $sourceFile);

            // 2. Transferência para arquivo temporário
            $destHandle = @fopen($tmpTarget, 'wb');
            if (! $destHandle) {
                flock($sourceHandle, LOCK_UN);
                fclose($sourceHandle);
                $msg = 'Não foi possível criar o arquivo temporário no destino extra.';
                self::recordCopyResult(false, $msg, $sourceFile, null);

                return ['success' => false, 'message' => $msg];
            }

            while (! feof($sourceHandle)) {
                $buffer = fread($sourceHandle, 65536);
                if ($buffer !== false) {
                    fwrite($destHandle, $buffer);
                }
            }

            fflush($destHandle);
            fclose($destHandle);

            // 3. Validação do arquivo temporário
            $tmpSize = is_file($tmpTarget) ? filesize($tmpTarget) : 0;
            $tmpHash = is_file($tmpTarget) ? hash_file('sha256', $tmpTarget) : null;

            // 4. Confirmação da imutabilidade da origem
            $finalSourceHash = hash_file('sha256', $sourceFile);
            $finalSourceSize = filesize($sourceFile);

            flock($sourceHandle, LOCK_UN);
            fclose($sourceHandle);

            if ($initialSourceHash !== $finalSourceHash || $initialSourceSize !== $finalSourceSize) {
                if (is_file($tmpTarget)) {
                    @unlink($tmpTarget);
                }
                $msg = 'Cópia abortada: arquivo de origem sofreu alteração durante a leitura.';
                self::recordCopyResult(false, $msg, $sourceFile, null);

                return ['success' => false, 'message' => $msg];
            }

            if ($initialSourceSize !== $tmpSize || $initialSourceHash !== $tmpHash) {
                if (is_file($tmpTarget)) {
                    @unlink($tmpTarget);
                }
                $msg = 'Cópia rejeitada: divergência de tamanho ou integridade SHA-256 no destino.';
                self::recordCopyResult(false, $msg, $sourceFile, null);

                return ['success' => false, 'message' => $msg];
            }

            // 5. Promoção atômica
            if (is_file($finalTarget)) {
                @unlink($finalTarget);
            }

            if (! @rename($tmpTarget, $finalTarget)) {
                if (is_file($tmpTarget)) {
                    @unlink($tmpTarget);
                }
                $msg = 'Falha ao promover o arquivo temporário para o destino final.';
                self::recordCopyResult(false, $msg, $sourceFile, null);

                return ['success' => false, 'message' => $msg];
            }

            $successMsg = "Cópia para o destino extra concluída com sucesso ({$sourceBasename}) [SHA-256 verificado].";
            self::recordCopyResult(true, $successMsg, $sourceFile, $finalTarget);

            return ['success' => true, 'message' => $successMsg];
        } catch (Throwable $e) {
            if (isset($tmpTarget) && is_file($tmpTarget)) {
                @unlink($tmpTarget);
            }

            $msg = 'Erro inesperado na cópia para o destino extra: '.$e->getMessage();
            self::recordCopyResult(false, $msg, $sourceFile, null);

            return ['success' => false, 'message' => $msg];
        }
    }
}
