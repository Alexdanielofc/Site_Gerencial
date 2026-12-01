<?php

namespace App\Http\Controllers;

use App\Support\BackupRunner;
use App\Support\BackupSettings;
use Illuminate\Http\RedirectResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\RateLimiter;
use Illuminate\View\View;

class BackupController extends Controller
{
    public const RESTORE_RATE_LIMIT_KEY = 'backup-restore-attempt';

    public function index(): View
    {
        $backups = BackupRunner::list();
        $restoreEnabled = (bool) config('backup.restore_enabled', true);
        $passwordConfigured = BackupSettings::isRestorePasswordConfigured();

        $totalBytes = array_sum(array_column($backups, 'size_bytes'));
        $totalFormatted = BackupRunner::formatBytes((int) $totalBytes);

        $lastRestore = null;
        $restoreStatusFile = storage_path('app/backup-restore-status.json');
        if (is_file($restoreStatusFile)) {
            $lastRestore = json_decode((string) file_get_contents($restoreStatusFile), true);
        }

        return view('modules.backup.settings', [
            'backups' => $backups,
            'effectiveBackupPath' => BackupSettings::effectiveBackupPath(),
            'totalFormatted' => $totalFormatted,
            'restoreEnabled' => $restoreEnabled && $passwordConfigured,
            'lastRestore' => $lastRestore,
        ]);
    }

    public function advanced(): View
    {
        $settings = BackupSettings::get();
        $passwordConfigured = BackupSettings::isRestorePasswordConfigured();
        $passwordStatus = BackupSettings::getPasswordStatus();

        return view('modules.backup.advanced', [
            'settings' => $settings,
            'passwordConfigured' => $passwordConfigured,
            'passwordStatus' => $passwordStatus,
        ]);
    }

    public function activateSchedule(Request $request): RedirectResponse
    {
        $validated = $request->validate([
            'schedule_time' => ['required', 'string', 'regex:/^(?:[01]\d|2[0-3]):[0-5]\d$/'],
        ], [
            'schedule_time.regex' => 'Informe um horário válido no formato HH:MM (ex: 17:50).',
        ]);

        $result = BackupSettings::activateSchedule($validated['schedule_time']);

        if (! $result['success']) {
            return redirect()
                ->route('backup.advanced')
                ->with('error', $result['message']);
        }

        return redirect()
            ->route('backup.advanced')
            ->with('success', $result['message']);
    }

    public function removeSchedule(): RedirectResponse
    {
        $result = BackupSettings::removeSchedule();

        if (! $result['success']) {
            return redirect()
                ->route('backup.advanced')
                ->with('error', $result['message']);
        }

        return redirect()
            ->route('backup.advanced')
            ->with('success', $result['message']);
    }

    public function updateRestorePassword(Request $request): RedirectResponse
    {
        if (! BackupSettings::isRestorePasswordConfigured()) {
            return redirect()
                ->route('backup.advanced')
                ->with('error', 'Nenhuma senha de restauração está configurada no sistema. Utilize ferramentas\\redefinir-senha-restauracao.bat para definir uma senha inicial.');
        }

        if (RateLimiter::tooManyAttempts(self::RESTORE_RATE_LIMIT_KEY, 5)) {
            $seconds = RateLimiter::availableIn(self::RESTORE_RATE_LIMIT_KEY);
            $minutes = max(1, (int) ceil($seconds / 60));

            return back()->withErrors([
                'current_password' => "Muitas tentativas incorretas. Aguarde {$minutes} minuto(s) ou execute ferramentas\\redefinir-senha-restauracao.bat.",
            ]);
        }

        $validated = $request->validate([
            'current_password' => ['required', 'string'],
            'new_password' => ['required', 'string', 'min:8', 'confirmed'],
        ], [
            'current_password.required' => 'Informe a senha de restauração atual.',
            'new_password.required' => 'Informe a nova senha de restauração.',
            'new_password.min' => 'A nova senha deve ter no mínimo 8 caracteres.',
            'new_password.confirmed' => 'A confirmação da nova senha não confere.',
        ]);

        if (! BackupSettings::verifyRestorePassword($validated['current_password'])) {
            RateLimiter::hit(self::RESTORE_RATE_LIMIT_KEY, 600);

            return back()->withErrors([
                'current_password' => 'A senha de restauração atual está incorreta.',
            ]);
        }

        RateLimiter::clear(self::RESTORE_RATE_LIMIT_KEY);
        BackupSettings::persistNewRestorePasswordHash($validated['new_password'], 'alterada pela central');

        return redirect()
            ->route('backup.advanced')
            ->with('success', 'Senha de restauração alterada com sucesso!');
    }

    public function run(): RedirectResponse
    {
        $result = BackupRunner::run();

        if (! $result['success']) {
            return redirect()
                ->route('backup.settings')
                ->with('error', $result['message']);
        }

        $extraMsg = '';
        if ($result['extra_copy'] !== null) {
            $extraMsg = ' Destino secundário: '.$result['extra_copy']['message'];
        }

        return redirect()
            ->route('backup.settings')
            ->with('success', $result['message'].$extraMsg);
    }

    public function updateExtraDestination(Request $request): RedirectResponse
    {
        $validated = $request->validate([
            'extra_destination_path' => ['nullable', 'string', 'max:500'],
        ]);

        $path = trim((string) ($validated['extra_destination_path'] ?? ''));

        BackupSettings::save([
            'extra_destination_path' => $path !== '' ? $path : null,
        ]);

        return redirect()
            ->route('backup.advanced')
            ->with('success', 'Destino extra atualizado com sucesso.');
    }

    public function testExtraDestination(Request $request): RedirectResponse
    {
        $target = $request->filled('extra_destination_path')
            ? (string) $request->input('extra_destination_path')
            : null;

        $result = BackupSettings::testDestination($target);

        if ($result['success']) {
            return redirect()
                ->route('backup.advanced')
                ->with('test_success', $result['message']);
        }

        return redirect()
            ->route('backup.advanced')
            ->with('test_error', $result['message']);
    }

    public function removeExtraDestination(): RedirectResponse
    {
        BackupSettings::save([
            'extra_destination_path' => null,
            'last_test_at' => null,
            'last_test_status' => null,
            'last_test_message' => null,
            'last_copy_at' => null,
            'last_copy_status' => null,
            'last_copy_message' => null,
        ]);

        return redirect()
            ->route('backup.advanced')
            ->with('success', 'Destino extra removido com sucesso.');
    }

    public function confirmRestore(string $file): View|RedirectResponse
    {
        if (! config('backup.restore_enabled', true) || ! BackupSettings::isRestorePasswordConfigured()) {
            abort(404);
        }

        if (! preg_match('/^[a-zA-Z0-9_\-]+\.sql$/', $file)) {
            abort(404);
        }

        $backupDir = BackupSettings::effectiveBackupPath();
        $target = rtrim($backupDir, '/\\').DIRECTORY_SEPARATOR.$file;

        if (! is_file($target)) {
            return redirect()
                ->route('backup.settings')
                ->with('error', 'Arquivo de backup não encontrado no disco.');
        }

        $size = (int) filesize($target);
        $sizeFormatted = BackupRunner::formatBytes($size);
        $mtime = filemtime($target) ?: time();
        $dateFormatted = Carbon::createFromTimestamp($mtime, config('app.timezone'))->format('d/m/Y H:i');

        return view('modules.backup.restore-confirm', [
            'file' => $file,
            'sizeFormatted' => $sizeFormatted,
            'dateFormatted' => $dateFormatted,
        ]);
    }

    public function restore(Request $request, string $file): RedirectResponse
    {
        if (! config('backup.restore_enabled', true) || ! BackupSettings::isRestorePasswordConfigured()) {
            abort(404);
        }

        if (! preg_match('/^[a-zA-Z0-9_\-]+\.sql$/', $file)) {
            abort(404);
        }

        if (RateLimiter::tooManyAttempts(self::RESTORE_RATE_LIMIT_KEY, 5)) {
            $seconds = RateLimiter::availableIn(self::RESTORE_RATE_LIMIT_KEY);
            $minutes = max(1, (int) ceil($seconds / 60));

            return back()->withInput($request->except('restore_password'))->withErrors([
                'restore_password' => "Limite de 5 tentativas excedido. Aguarde {$minutes} minuto(s) ou execute ferramentas\\redefinir-senha-restauracao.bat.",
            ]);
        }

        $request->validate([
            'confirm_text' => ['required', 'string'],
            'restore_password' => ['required', 'string'],
        ], [
            'restore_password.required' => 'Informe a senha de autorização do administrador para restaurar.',
        ]);

        if (trim($request->input('confirm_text')) !== 'RESTAURAR') {
            return back()->withInput($request->except('restore_password'))->withErrors([
                'confirm_text' => 'Você deve digitar exatamente a palavra RESTAURAR em maiúsculas para confirmar.',
            ]);
        }

        if (! BackupSettings::verifyRestorePassword((string) $request->input('restore_password'))) {
            RateLimiter::hit(self::RESTORE_RATE_LIMIT_KEY, 600);

            return back()->withInput($request->except('restore_password'))->withErrors([
                'restore_password' => 'Senha de autorização incorreta. Solicite a senha ao responsável pelo sistema.',
            ]);
        }

        RateLimiter::clear(self::RESTORE_RATE_LIMIT_KEY);

        $result = BackupRunner::restore($file);

        if (! $result['success']) {
            return redirect()
                ->route('backup.settings')
                ->with('error', $result['message']);
        }

        return redirect()
            ->route('backup.settings')
            ->with('success', $result['message']);
    }
}
