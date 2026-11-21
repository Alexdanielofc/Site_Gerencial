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
            self::save([
                'last_copy_at' => Carbon::now(config('app.timezone'))->format('d/m/Y H:i'),
                'last_copy_status' => 'error',
                'last_copy_message' => $msg,
            ]);

            return ['success' => false, 'message' => $msg];
        }

        try {
            if (! is_dir($dest)) {
                @mkdir($dest, 0755, true);
            }

            $targetPath = rtrim($dest, '/\\').DIRECTORY_SEPARATOR.basename($sourceFile);

            if (! @copy($sourceFile, $targetPath)) {
                $error = error_get_last()['message'] ?? 'Falha na cópia do arquivo.';
                $cleanError = preg_split('/[\r\n]+/', $error)[0] ?? 'Permissão negada ou destino inválido.';
                $msg = 'Falha ao copiar para o destino extra: '.$cleanError;

                self::save([
                    'last_copy_at' => Carbon::now(config('app.timezone'))->format('d/m/Y H:i'),
                    'last_copy_status' => 'error',
                    'last_copy_message' => $msg,
                ]);

                return ['success' => false, 'message' => $msg];
            }

            if (! is_file($targetPath) || filesize($targetPath) !== filesize($sourceFile)) {
                $msg = 'Arquivo copiado para o destino extra é inválido ou incompleto.';
                self::save([
                    'last_copy_at' => Carbon::now(config('app.timezone'))->format('d/m/Y H:i'),
                    'last_copy_status' => 'error',
                    'last_copy_message' => $msg,
                ]);

                return ['success' => false, 'message' => $msg];
            }

            $msg = 'Cópia para o destino extra concluída com sucesso ('.basename($sourceFile).').';
            self::save([
                'last_copy_at' => Carbon::now(config('app.timezone'))->format('d/m/Y H:i'),
                'last_copy_status' => 'ok',
                'last_copy_message' => $msg,
            ]);

            return ['success' => true, 'message' => $msg];
        } catch (Throwable $e) {
            $msg = 'Erro inesperado na cópia para o destino extra: '.$e->getMessage();
            self::save([
                'last_copy_at' => Carbon::now(config('app.timezone'))->format('d/m/Y H:i'),
                'last_copy_status' => 'error',
                'last_copy_message' => $msg,
            ]);

            return ['success' => false, 'message' => $msg];
        }
    }
}
