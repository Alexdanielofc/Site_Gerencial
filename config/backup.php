<?php

$portableDump = base_path('runtime/mysql/bin/mysqldump.exe');
$portableMysql = base_path('runtime/mysql/bin/mysql.exe');

// Em produção/portátil, os binários DEVEM existir em runtime/mysql/bin.
// Se não existirem (como no ambiente de desenvolvimento inicial), faz fallback controlado.
$defaultDump = file_exists($portableDump) ? $portableDump : (file_exists('C:\\tools\\mysql\\current\\bin\\mysqldump.exe') ? 'C:\\tools\\mysql\\current\\bin\\mysqldump.exe' : 'mysqldump');
$defaultMysql = file_exists($portableMysql) ? $portableMysql : (file_exists('C:\\tools\\mysql\\current\\bin\\mysql.exe') ? 'C:\\tools\\mysql\\current\\bin\\mysql.exe' : 'mysql');

return [
    'path' => env('BACKUP_PATH') ?: base_path('backups'),
    'mysqldump_path' => env('MYSQLDUMP_PATH', $defaultDump),
    'mysql_path' => env('MYSQL_PATH', $defaultMysql),
    'timeout' => (int) env('BACKUP_TIMEOUT', 300),
    'extra_timeout' => (int) env('BACKUP_EXTRA_TIMEOUT', 120),
    'test_timeout' => (int) env('BACKUP_TEST_TIMEOUT', 5),
    'retention_count' => (int) env('BACKUP_RETENTION_COUNT', 30),
    'info_max_days' => 2,
    'warning_max_days' => 7,
    'restore_enabled' => filter_var(env('BACKUP_RESTORE_ENABLED', true), FILTER_VALIDATE_BOOLEAN),
    'restore_password' => (string) env('BACKUP_RESTORE_PASSWORD', 'adminaprova'),
];
