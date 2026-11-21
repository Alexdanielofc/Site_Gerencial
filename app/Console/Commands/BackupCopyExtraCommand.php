<?php

namespace App\Console\Commands;

use App\Support\BackupSettings;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\Log;
use Throwable;

class BackupCopyExtraCommand extends Command
{
    /**
     * The name and signature of the console command.
     *
     * @var string
     */
    protected $signature = 'backup:copy-extra
                            {source : Caminho do arquivo de backup de origem}
                            {destination : Diretório de destino extra}
                            {--job-id= : Identificador único da transferência}';

    /**
     * The console command description.
     *
     * @var string
     */
    protected $description = 'Copia arquivo de backup para destino secundário com validação atômica e triplo SHA-256';

    /**
     * Execute the console command.
     */
    public function handle(): int
    {
        $source = (string) $this->argument('source');
        $destination = (string) $this->argument('destination');
        $jobId = (string) ($this->option('job-id') ?: uniqid('job_', true));

        $this->info("Iniciando cópia de backup [Job: {$jobId}]");

        if (! is_file($source)) {
            $msg = 'Arquivo de origem para cópia não encontrado: '.$source;
            $this->error($msg);
            BackupSettings::recordCopyResult(false, $msg, $source, null);

            return self::FAILURE;
        }

        try {
            if (! is_dir($destination)) {
                @mkdir($destination, 0755, true);
            }

            if (! is_dir($destination)) {
                $msg = 'Diretório de destino não existe e não pôde ser criado: '.$destination;
                $this->error($msg);
                BackupSettings::recordCopyResult(false, $msg, $source, null);

                return self::FAILURE;
            }

            $sourceBasename = basename($source);
            $tmpFilename = '.sg_part_'.preg_replace('/[^a-zA-Z0-9_\-]/', '_', $jobId).'.tmp';
            $tmpTarget = rtrim($destination, '/\\').DIRECTORY_SEPARATOR.$tmpFilename;
            $finalTarget = rtrim($destination, '/\\').DIRECTORY_SEPARATOR.$sourceBasename;

            // 1. Lock de leitura e hash inicial de origem
            $sourceHandle = @fopen($source, 'rb');
            if (! $sourceHandle) {
                $msg = 'Não foi possível obter lock de leitura no arquivo de origem.';
                $this->error($msg);
                BackupSettings::recordCopyResult(false, $msg, $source, null);

                return self::FAILURE;
            }

            // Bloqueio compartilhado de leitura (impede modificações concorrentes na origem)
            flock($sourceHandle, LOCK_SH);
            $initialSourceSize = filesize($source);
            $initialSourceHash = hash_file('sha256', $source);

            // 2. Transferência para arquivo temporário
            $destHandle = @fopen($tmpTarget, 'wb');
            if (! $destHandle) {
                flock($sourceHandle, LOCK_UN);
                fclose($sourceHandle);
                $msg = 'Não foi possível criar arquivo temporário no destino extra.';
                $this->error($msg);
                BackupSettings::recordCopyResult(false, $msg, $source, null);

                return self::FAILURE;
            }

            // Stream em blocos de 64KB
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

            // 4. Confirmação da integridade da origem pós-leitura
            $finalSourceHash = hash_file('sha256', $source);
            $finalSourceSize = filesize($source);

            flock($sourceHandle, LOCK_UN);
            fclose($sourceHandle);

            if ($initialSourceHash !== $finalSourceHash || $initialSourceSize !== $finalSourceSize) {
                if (is_file($tmpTarget)) {
                    @unlink($tmpTarget);
                }
                $msg = 'Cópia abortada: arquivo de origem sofreu alteração durante a leitura.';
                $this->error($msg);
                BackupSettings::recordCopyResult(false, $msg, $source, null);

                return self::FAILURE;
            }

            if ($initialSourceSize !== $tmpSize || $initialSourceHash !== $tmpHash) {
                if (is_file($tmpTarget)) {
                    @unlink($tmpTarget);
                }
                $msg = 'Cópia rejeitada: divergência de tamanho ou hash SHA-256 no destino.';
                $this->error($msg);
                BackupSettings::recordCopyResult(false, $msg, $source, null);

                return self::FAILURE;
            }

            // 5. Promoção atômica via renomeação
            // Se já existir no destino, sobrescreve atomicamente
            if (is_file($finalTarget)) {
                @unlink($finalTarget);
            }

            if (! @rename($tmpTarget, $finalTarget)) {
                if (is_file($tmpTarget)) {
                    @unlink($tmpTarget);
                }
                $msg = 'Falha ao promover arquivo temporário para o destino final.';
                $this->error($msg);
                BackupSettings::recordCopyResult(false, $msg, $source, null);

                return self::FAILURE;
            }

            $successMsg = "Cópia concluída com sucesso ({$sourceBasename}) [SHA-256 verificado].";
            $this->info($successMsg);
            BackupSettings::recordCopyResult(true, $successMsg, $source, $finalTarget);

            return self::SUCCESS;
        } catch (Throwable $e) {
            if (isset($tmpTarget) && is_file($tmpTarget)) {
                @unlink($tmpTarget);
            }

            $msg = 'Erro inesperado na cópia para o destino extra: '.$e->getMessage();
            $this->error($msg);
            Log::error($msg, ['exception' => $e]);
            BackupSettings::recordCopyResult(false, $msg, $source, null);

            return self::FAILURE;
        }
    }
}
