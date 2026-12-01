<?php

namespace App\Console\Commands;

use App\Http\Controllers\BackupController;
use App\Support\BackupSettings;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\RateLimiter;

class BackupResetPasswordCommand extends Command
{
    protected $signature = 'backup:reset-password
                            {--actor= : Usuário do Windows que executou a redefinição}
                            {--force : Não solicita confirmação interativa}';

    protected $description = 'Gera uma nova senha aleatória de restauração de backup, grava apenas o hash no .env e zera o bloqueio de tentativas';

    public function handle(): int
    {
        if (! $this->option('force')) {
            $confirm = $this->ask('Para confirmar a geração de uma NOVA senha de restauração (a anterior será invalidada), digite SIM');
            if (strtoupper(trim((string) $confirm)) !== 'SIM') {
                $this->warn('Operação cancelada pelo usuário.');

                return self::FAILURE;
            }
        }

        $actor = trim((string) ($this->option('actor') ?: getenv('USERNAME') ?: get_current_user() ?: 'terminal'));
        $newPassword = self::generateReadablePassword();

        BackupSettings::persistNewRestorePasswordHash($newPassword, 'redefinida via terminal', $actor);
        RateLimiter::clear(BackupController::RESTORE_RATE_LIMIT_KEY);

        try {
            Artisan::call('config:clear');
        } catch (\Throwable) {
        }

        $this->newLine();
        $this->info('==========================================================');
        $this->info('  NOVA SENHA DE RESTAURAÇÃO GERADA COM SUCESSO');
        $this->info('==========================================================');
        $this->line('  Senha (exibida apenas UMA vez): '.$newPassword);
        $this->line('  Usuário executor:               '.$actor);
        $this->info('==========================================================');
        $this->warn('IMPORTANTE: Anote esta senha em local seguro agora. Ela é salva apenas como hash e não poderá ser exibida novamente.');
        $this->newLine();

        return self::SUCCESS;
    }

    public static function generateReadablePassword(): string
    {
        $alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
        $part = function (int $len) use ($alphabet): string {
            $out = '';
            $max = strlen($alphabet) - 1;
            for ($i = 0; $i < $len; $i++) {
                $out .= $alphabet[random_int(0, $max)];
            }

            return $out;
        };

        return 'SG-'.$part(4).'-'.$part(4);
    }
}
