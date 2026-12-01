<x-layout title="Central de Backup">
    <div class="mx-auto flex max-w-7xl flex-col gap-6 px-5 py-8 sm:px-8 sm:py-10">
        <x-page-header
            title="Central de Backup"
            description="Acompanhe os backups locais armazenados, gere novas cópias e execute restaurações."
            :back-href="route('site.index')"
            back-label="Voltar ao início"
        >
            <x-slot:actions>
                <form action="{{ route('backup.run') }}" method="POST" onsubmit="return confirm('Deseja gerar um novo backup do banco de dados agora?')">
                    @csrf
                    <x-button variant="primary" type="submit">
                        <span class="inline-flex items-center gap-2">
                            <svg class="size-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M4 16v1a3 3 0 003 3h10a3 3 0 003-3v-1m-4-8l-4-4m0 0L8 8m4-4v12" />
                            </svg>
                            GERAR BACKUP AGORA
                        </span>
                    </x-button>
                </form>
                <x-button variant="secondary" :href="route('backup.advanced')">AVANÇADO</x-button>
            </x-slot:actions>
        </x-page-header>

        <x-flash />

        {{-- Estatísticas rápidas --}}
        <div class="grid grid-cols-1 gap-4 sm:grid-cols-3">
            <x-stat
                label="Total de backups locais"
                :value="count($backups)"
                tone="blue"
            />
            <x-stat
                label="Espaço ocupado em disco"
                :value="$totalFormatted"
                tone="neutral"
            />
            <x-stat
                label="Último backup realizado"
                :value="count($backups) > 0 ? $backups[0]['created_at_formatted'] : 'Nenhum'"
                :tone="count($backups) > 0 ? 'green' : 'amber'"
            />
        </div>

        @if ($lastRestore !== null)
            <x-card size="md">
                <div class="flex flex-col gap-2">
                    <div class="flex items-center justify-between">
                        <h2 class="text-base font-semibold">Última Restauração Realizada</h2>
                        @if (($lastRestore['status'] ?? '') === 'success')
                            <span class="inline-flex items-center gap-1 rounded-full border border-grn2 bg-grn1 px-2.5 py-0.5 text-xs font-medium text-grn7">
                                Sucesso
                            </span>
                        @else
                            <span class="inline-flex items-center gap-1 rounded-full border border-red2 bg-red1 px-2.5 py-0.5 text-xs font-medium text-red7">
                                Falha
                            </span>
                        @endif
                    </div>
                    <p class="text-sm text-ink-soft">
                        Data: <span class="font-medium text-ink">{{ $lastRestore['restored_at'] ?? 'N/D' }}</span> |
                        Arquivo: <span class="font-medium text-ink">{{ $lastRestore['filename'] ?? 'N/D' }}</span>
                        @if (! empty($lastRestore['pre_restore_backup']))
                            | Backup de segurança: <span class="font-medium text-ink">{{ $lastRestore['pre_restore_backup'] }}</span>
                        @endif
                    </p>
                    @if (! empty($lastRestore['message']))
                        <p class="text-xs text-ink-muted">{{ $lastRestore['message'] }}</p>
                    @endif
                </div>
            </x-card>
        @endif

        {{-- Lista de backups existentes --}}
        <x-card size="lg">
            <div class="flex flex-col gap-4">
                <div class="flex items-center justify-between border-b border-line pb-3">
                    <div>
                        <h2 class="text-lg font-semibold">Backups Locais Armazenados</h2>
                        <p class="text-sm text-ink-soft">
                            Pasta ativa: <code class="rounded bg-surface-2 px-1.5 py-0.5 text-xs">{{ $effectiveBackupPath }}</code>
                        </p>
                    </div>
                    <span class="text-xs text-ink-muted">Retenção padrão: 30 backups mais recentes</span>
                </div>

                @if (empty($backups))
                    <div class="py-8 text-center text-sm text-ink-muted">
                        Nenhum backup encontrado na pasta local.
                    </div>
                @else
                    <div class="overflow-x-auto">
                        <table class="w-full text-left text-sm">
                            <thead class="border-b border-line text-xs font-semibold text-ink-soft">
                                <tr>
                                    <th class="py-2.5 pr-4">Nome do arquivo</th>
                                    <th class="px-4 py-2.5">Data e Hora</th>
                                    <th class="px-4 py-2.5">Tamanho</th>
                                    <th class="px-4 py-2.5">Integridade</th>
                                    @if ($restoreEnabled)
                                        <th class="py-2.5 pl-4 text-right">Ações</th>
                                    @endif
                                </tr>
                            </thead>
                            <tbody class="divide-y divide-line">
                                @foreach ($backups as $b)
                                    <tr class="hover:bg-surface-2/50">
                                        <td class="py-3 pr-4 font-mono text-xs text-ink">
                                            {{ $b['filename'] }}
                                            @if ($b['is_pre_restore'])
                                                <span class="ml-1.5 inline-flex rounded bg-surface-3 px-1.5 py-0.5 text-[10px] font-sans font-medium text-ink-muted">
                                                    Pré-restauração
                                                </span>
                                            @endif
                                        </td>
                                        <td class="px-4 py-3 text-ink-soft whitespace-nowrap">
                                            {{ $b['created_at_formatted'] }}
                                        </td>
                                        <td class="px-4 py-3 font-mono text-xs text-ink-soft whitespace-nowrap">
                                            {{ $b['size_formatted'] }}
                                        </td>
                                        <td class="px-4 py-3 whitespace-nowrap">
                                            @if ($b['is_valid'])
                                                <span class="inline-flex items-center gap-1 text-xs font-medium text-grn7">
                                                    <span class="size-1.5 rounded-full bg-grn6"></span>
                                                    Completo
                                                </span>
                                            @else
                                                <span class="inline-flex items-center gap-1 text-xs font-medium text-red7">
                                                    <span class="size-1.5 rounded-full bg-red6"></span>
                                                    Inválido
                                                </span>
                                            @endif
                                        </td>
                                        @if ($restoreEnabled)
                                            <td class="py-3 pl-4 text-right whitespace-nowrap">
                                                <a
                                                    href="{{ route('backup.restore.confirm', ['file' => $b['filename']]) }}"
                                                    class="inline-flex items-center rounded border border-line bg-surface-1 px-2.5 py-1 text-xs font-medium text-ink shadow-sm hover:bg-surface-2 hover:text-red6"
                                                >
                                                    Restaurar
                                                </a>
                                            </td>
                                        @endif
                                    </tr>
                                @endforeach
                            </tbody>
                        </table>
                    </div>
                @endif
            </div>
        </x-card>
    </div>
</x-layout>
