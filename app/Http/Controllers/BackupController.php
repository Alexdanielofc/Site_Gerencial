<?php

namespace App\Http\Controllers;

use App\Support\BackupRunner;
use App\Support\BackupSettings;
use Illuminate\Http\RedirectResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Carbon;
use Illuminate\View\View;

class BackupController extends Controller
{
    public function index(): View
    {
        $backups = BackupRunner::list();
        $settings = BackupSettings::get();
        $restoreEnabled = (bool) config('backup.restore_enabled', false);

        $totalBytes = array_sum(array_column($backups, 'size_bytes'));
        $totalFormatted = BackupRunner::formatBytes((int) $totalBytes);

        $lastRestore = null;
        $restoreStatusFile = storage_path('app/backup-restore-status.json');
        if (is_file($restoreStatusFile)) {
            $lastRestore = json_decode((string) file_get_contents($restoreStatusFile), true);
        }

        return view('modules.backup.settings', [
            'backups' => $backups,
            'settings' => $settings,
            'effectiveBackupPath' => BackupSettings::effectiveBackupPath(),
            'defaultBackupPath' => (string) config('backup.path', base_path('backups')),
            'totalFormatted' => $totalFormatted,
            'restoreEnabled' => $restoreEnabled,
            'lastRestore' => $lastRestore,
        ]);
    }

    public function updatePrimaryPath(Request $request): RedirectResponse
    {
        $validated = $request->validate([
            'primary_backup_path' => ['nullable', 'string', 'max:500'],
        ]);

        $path = trim((string) ($validated['primary_backup_path'] ?? ''));

        if ($path !== '') {
            if (! is_dir($path)) {
                @mkdir($path, 0755, true);
            }
            if (! is_dir($path) || ! is_writable($path)) {
                return redirect()
                    ->route('backup.settings')
                    ->with('error', 'A pasta informada não existe ou não possui permissão de escrita.');
            }
        }

        BackupSettings::save([
            'primary_backup_path' => $path !== '' ? $path : null,
        ]);

        return redirect()
            ->route('backup.settings')
            ->with('success', $path !== '' ? 'Pasta de backups locais atualizada com sucesso.' : 'Pasta de backups restaurada para o padrão.');
    }

    public function activateSchedule(Request $request): RedirectResponse
    {
        $validated = $request->validate([
            'schedule_time' => ['required', 'string', 'regex:/^(?:[01]\d|2[0-3]):[0-5]\d$/'],
        ], [
            'schedule_time.regex' => 'Informe um horário válido no formato HH:MM (ex: 20:00).',
        ]);

        $result = BackupSettings::activateSchedule($validated['schedule_time']);

        if (! $result['success']) {
            return redirect()
                ->route('backup.settings')
                ->with('error', $result['message']);
        }

        return redirect()
            ->route('backup.settings')
            ->with('success', $result['message']);
    }

    public function removeSchedule(): RedirectResponse
    {
        $result = BackupSettings::removeSchedule();

        if (! $result['success']) {
            return redirect()
                ->route('backup.settings')
                ->with('error', $result['message']);
        }

        return redirect()
            ->route('backup.settings')
            ->with('success', $result['message']);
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
            ->route('backup.settings')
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
                ->route('backup.settings')
                ->with('test_success', $result['message']);
        }

        return redirect()
            ->route('backup.settings')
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
            ->route('backup.settings')
            ->with('success', 'Destino extra removido com sucesso.');
    }

    public function confirmRestore(string $file): View|RedirectResponse
    {
        if (! config('backup.restore_enabled', false)) {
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
        if (! config('backup.restore_enabled', false)) {
            abort(404);
        }

        if (! preg_match('/^[a-zA-Z0-9_\-]+\.sql$/', $file)) {
            abort(404);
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

        $expectedPassword = (string) config('backup.restore_password', 'adminaprova');
        if ($request->input('restore_password') !== $expectedPassword) {
            return back()->withInput($request->except('restore_password'))->withErrors([
                'restore_password' => 'Senha de autorização incorreta. Solicite a senha ao responsável pelo sistema.',
            ]);
        }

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
