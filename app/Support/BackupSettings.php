<?php

namespace App\Support;

use Illuminate\Support\Carbon;
use Throwable;

class BackupSettings
{
    protected static function filePath(): string
    {
        return storage_path('app/backup-settings.json');
    }

    /**
     * @return array{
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
