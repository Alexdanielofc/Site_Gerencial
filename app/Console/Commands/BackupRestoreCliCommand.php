<?php

namespace App\Console\Commands;

use App\Support\BackupRunner;
use Illuminate\Console\Command;

class BackupRestoreCliCommand extends Command
{
    protected $signature = 'backup:restore-cli {--file= : Nome do arquivo .sql opcional}';

    protected $description = 'Restaura um backup do banco de dados pelo terminal com todas as salvaguardas de segurança';

    public function handle(): int
    {
        $backups = array_values(array_filter(BackupRunner::list(), fn (array $b) => $b['is_valid']));

        if (empty($backups)) {
            $this->error('Nenhum arquivo de backup válido foi encontrado na pasta backups/.');

            return self::FAILURE;
        }

        $selectedFilename = trim((string) $this->option('file'));

        if ($selectedFilename === '') {
            $this->info('Backups válidos disponíveis para restauração:');
            $this->newLine();

            foreach ($backups as $idx => $b) {
                $num = $idx + 1;
                $tag = $b['is_pre_restore'] ? ' [Pré-restauração]' : '';
                $this->line("  [{$num}] {$b['filename']} ({$b['size_formatted']} - {$b['created_at_formatted']}){$tag}");
            }

            $this->newLine();
            $choice = (int) $this->ask('Digite o NÚMERO do backup que deseja restaurar (ou 0 para cancelar)', '0');

            if ($choice < 1 || $choice > count($backups)) {
                $this->warn('Operação cancelada.');

                return self::FAILURE;
            }

            $selectedFilename = $backups[$choice - 1]['filename'];
        }

        $this->newLine();
        $this->warn("ATENÇÃO: O banco de dados atual será substituído pelo arquivo: {$selectedFilename}");
        $this->line('Um backup de segurança automático (pre-restauracao_) será criado antes da substituição.');

        $confirm = $this->ask('Para confirmar e iniciar a restauração, digite exatamente RESTAURAR');
        if (trim((string) $confirm) !== 'RESTAURAR') {
            $this->error('Confirmação inválida. Você deve digitar RESTAURAR em letras maiúsculas. Operação abortada.');

            return self::FAILURE;
        }

        $this->info('Executando backup de segurança pré-restauração e restaurando banco...');
        $result = BackupRunner::restore($selectedFilename);

        if (! $result['success']) {
            $this->error($result['message']);

            return self::FAILURE;
        }

        $this->newLine();
        $this->info('[SUCESSO] '.$result['message']);
        if (! empty($result['pre_restore_backup'])) {
            $this->line('Backup de segurança gerado: '.$result['pre_restore_backup']);
        }

        return self::SUCCESS;
    }
}
