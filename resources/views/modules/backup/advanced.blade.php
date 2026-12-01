<x-layout title="Backup — Configurações Avançadas">
    <div class="mx-auto flex max-w-7xl flex-col gap-6 px-5 py-8 sm:px-8 sm:py-10">
        <x-page-header
            title="Backup — Avançado"
            description="Gerencie o agendamento automático diário, a senha de restauração e o destino secundário de cópias."
            :back-href="route('backup.settings')"
            back-label="Voltar para Central de Backup"
        />

        <x-flash />

        @if (session('test_success'))
            <x-alert type="success">
                {{ session('test_success') }}
            </x-alert>
        @endif

        @if (session('test_error'))
            <x-alert type="danger">
                {{ session('test_error') }}
            </x-alert>
        @endif

        {{-- 1. Agendamento Diário Automático --}}
        <x-card size="lg">
            <div class="flex flex-col gap-5">
                <div class="flex flex-wrap items-start justify-between gap-4 border-b border-line pb-4">
                    <div>
                        <h2 class="text-lg font-semibold">Agendamento Automático Diário</h2>
                        <p class="mt-1 text-sm text-ink-soft">
                            Configure o horário do backup diário automático (se o PC estiver desligado no horário, o Windows executa assim que ligar). Os arquivos locais ficam sempre protegidos na pasta padrão do sistema.
                        </p>
                    </div>
                    <div>
                        @if (! empty($settings['schedule_active']))
                            <span class="inline-flex items-center gap-1.5 rounded-full border border-grn2 bg-grn1 px-3 py-1 text-xs font-semibold text-grn7">
                                <span class="size-2 rounded-full bg-grn6"></span>
                                Agendado diariamente às {{ $settings['schedule_time'] ?? '17:50' }}
                            </span>
                        @else
                            <span class="inline-flex items-center gap-1.5 rounded-full border border-amb2 bg-amb1 px-3 py-1 text-xs font-semibold text-amb7">
                                <span class="size-2 rounded-full bg-amb6"></span>
                                Agendamento inativo
                            </span>
                        @endif
                    </div>
                </div>

                <div class="flex flex-col gap-3 rounded-lg border border-line bg-surface-2 p-4 sm:flex-row sm:items-end sm:justify-between">
                    <form action="{{ route('backup.schedule.activate') }}" method="POST" class="flex flex-col gap-3 sm:flex-row sm:items-end">
                        @csrf
                        <div>
                            <label for="schedule_time" class="block text-sm font-medium text-ink">
                                Horário do backup diário
                            </label>
                            <input
                                type="time"
                                id="schedule_time"
                                name="schedule_time"
                                value="{{ old('schedule_time', $settings['schedule_time'] ?? '17:50') }}"
                                required
                                class="mt-1 block w-40 rounded-md border border-line bg-surface-1 px-3 py-2 text-sm font-mono text-ink shadow-sm focus:border-blu6 focus:outline-none focus:ring-1 focus:ring-blu6"
                            />
                        </div>
                        <x-button variant="primary" type="submit">
                            {{ ! empty($settings['schedule_active']) ? 'Atualizar horário do agendamento' : 'Ativar agendamento diário' }}
                        </x-button>
                    </form>

                    @if (! empty($settings['schedule_active']))
                        <form action="{{ route('backup.schedule.remove') }}" method="POST" onsubmit="return confirm('Deseja remover o agendamento automático diário?')">
                            @csrf
                            @method('DELETE')
                            <x-button variant="secondary" type="submit">
                                <span class="text-red6">Remover agendamento</span>
                            </x-button>
                        </form>
                    @endif
                </div>
            </div>
        </x-card>

        {{-- 2. Segurança e Senha de Restauração --}}
        <x-card size="lg">
            <div class="flex flex-col gap-5">
                <div class="flex flex-wrap items-start justify-between gap-4 border-b border-line pb-4">
                    <div>
                        <h2 class="text-lg font-semibold">Segurança e Senha de Restauração</h2>
                        <p class="mt-1 text-sm text-ink-soft">
                            A restauração de backups é protegida por senha criptografada exclusiva desta instalação. Caso a senha seja perdida, execute <code class="rounded bg-surface-2 px-1.5 py-0.5 text-xs">ferramentas\redefinir-senha-restauracao.bat</code> no computador do sistema.
                        </p>
                    </div>
                    <div>
                        @if ($passwordConfigured)
                            <span class="inline-flex items-center gap-1.5 rounded-full border border-grn2 bg-grn1 px-3 py-1 text-xs font-semibold text-grn7">
                                <span class="size-2 rounded-full bg-grn6"></span>
                                Restauração protegida por senha
                            </span>
                        @else
                            <span class="inline-flex items-center gap-1.5 rounded-full border border-red2 bg-red1 px-3 py-1 text-xs font-semibold text-red7">
                                <span class="size-2 rounded-full bg-red6"></span>
                                Senha não configurada (Restauração indisponível)
                            </span>
                        @endif
                    </div>
                </div>

                @if ($passwordStatus !== null && ! empty($passwordStatus['updated_at']))
                    <div class="rounded-lg border border-line bg-surface-2 px-4 py-2.5 text-xs text-ink-soft">
                        Senha de restauração redefinida em <span class="font-semibold text-ink">{{ $passwordStatus['updated_at'] }}</span>
                        @if (! empty($passwordStatus['updated_by']))
                            (usuário Windows: <span class="font-mono text-ink">{{ $passwordStatus['updated_by'] }}</span> — ação: {{ $passwordStatus['action'] ?? 'redefinida' }})
                        @endif
                    </div>
                @endif

                @if ($passwordConfigured)
                    <details class="group rounded-lg border border-line bg-surface-1 p-4" @if($errors->has('current_password') || $errors->has('new_password')) open @endif>
                        <summary class="flex cursor-pointer list-none items-center justify-between text-sm font-semibold text-ink">
                            <span>Alterar senha de restauração</span>
                            <span class="text-xs font-normal text-blu6 group-open:hidden">Clique para abrir</span>
                            <span class="hidden text-xs font-normal text-ink-muted group-open:inline">Fechar</span>
                        </summary>

                        <form action="{{ route('backup.restore.password.update') }}" method="POST" class="mt-4 grid grid-cols-1 gap-4 border-t border-line pt-4 sm:grid-cols-3">
                            @csrf
                            @method('PUT')

                            <div>
                                <label for="current_password" class="block text-xs font-medium text-ink">
                                    Senha atual
                                </label>
                                <input
                                    type="password"
                                    id="current_password"
                                    name="current_password"
                                    required
                                    autocomplete="off"
                                    class="mt-1 block w-full rounded-md border border-line bg-surface-1 px-3 py-2 text-sm text-ink shadow-sm focus:border-blu6 focus:outline-none focus:ring-1 focus:ring-blu6"
                                />
                                @error('current_password')
                                    <p class="mt-1 text-xs text-red6">{{ $message }}</p>
                                @enderror
                            </div>

                            <div>
                                <label for="new_password" class="block text-xs font-medium text-ink">
                                    Nova senha (mín. 8 caracteres)
                                </label>
                                <input
                                    type="password"
                                    id="new_password"
                                    name="new_password"
                                    required
                                    minlength="8"
                                    autocomplete="off"
                                    class="mt-1 block w-full rounded-md border border-line bg-surface-1 px-3 py-2 text-sm text-ink shadow-sm focus:border-blu6 focus:outline-none focus:ring-1 focus:ring-blu6"
                                />
                                @error('new_password')
                                    <p class="mt-1 text-xs text-red6">{{ $message }}</p>
                                @enderror
                            </div>

                            <div>
                                <label for="new_password_confirmation" class="block text-xs font-medium text-ink">
                                    Confirmar nova senha
                                </label>
                                <div class="mt-1 flex gap-2">
                                    <input
                                        type="password"
                                        id="new_password_confirmation"
                                        name="new_password_confirmation"
                                        required
                                        minlength="8"
                                        autocomplete="off"
                                        class="block w-full rounded-md border border-line bg-surface-1 px-3 py-2 text-sm text-ink shadow-sm focus:border-blu6 focus:outline-none focus:ring-1 focus:ring-blu6"
                                    />
                                    <x-button variant="primary" type="submit">Salvar</x-button>
                                </div>
                            </div>
                        </form>
                    </details>
                @endif
            </div>
        </x-card>

        {{-- 3. Destino Secundário (Pendrive, HD Externo ou Rede) --}}
        <x-card size="lg">
            <div class="flex flex-col gap-5">
                <div class="border-b border-line pb-4">
                    <h2 class="text-lg font-semibold">Destino Secundário (Pendrive, HD Externo ou Rede)</h2>
                    <p class="mt-1 text-sm text-ink-soft">
                        Ao gerar um backup, o sistema salvará uma cópia adicional automaticamente nesta pasta caso configurada.
                    </p>
                </div>

                <form action="{{ route('backup.extra.update') }}" method="POST" class="flex flex-col gap-4">
                    @csrf
                    @method('PUT')

                    <div>
                        <label for="extra_destination_path" class="block text-sm font-medium text-ink">
                            Caminho da pasta de destino extra
                        </label>
                        <div class="mt-1 flex flex-col gap-3 sm:flex-row">
                            <input
                                type="text"
                                id="extra_destination_path"
                                name="extra_destination_path"
                                value="{{ old('extra_destination_path', $settings['extra_destination_path'] ?? '') }}"
                                placeholder="Ex: E:\Backups ou \\servidor\compartilhamento\backups"
                                class="block w-full rounded-md border border-line bg-surface-1 px-3 py-2 text-sm text-ink shadow-sm placeholder:text-ink-muted focus:border-blu6 focus:outline-none focus:ring-1 focus:ring-blu6"
                            />
                            <div class="flex shrink-0 items-center gap-2">
                                <x-button variant="primary" type="submit">Salvar caminho</x-button>
                            </div>
                        </div>
                    </div>
                </form>

                {{-- Ações e diagnósticos do destino secundário --}}
                @if (! empty($settings['extra_destination_path']))
                    <div class="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-line bg-surface-2 p-3 text-sm">
                        <div class="flex flex-col gap-1">
                            <div>
                                <span class="font-medium text-ink">Último teste:</span>
                                @if ($settings['last_test_status'] === 'ok')
                                    <span class="inline-flex items-center gap-1 rounded px-1.5 py-0.5 text-xs font-medium text-grn7 bg-grn1 border border-grn2">Acessível</span>
                                @elseif ($settings['last_test_status'] === 'error')
                                    <span class="inline-flex items-center gap-1 rounded px-1.5 py-0.5 text-xs font-medium text-red7 bg-red1 border border-red2">Falha</span>
                                @else
                                    <span class="text-ink-muted">Ainda não testado</span>
                                @endif
                                <span class="ml-1 text-xs text-ink-soft">({{ $settings['last_test_at'] ?? 'Nunca' }})</span>
                            </div>
                            @if (! empty($settings['last_test_message']))
                                <p class="text-xs text-ink-soft">{{ $settings['last_test_message'] }}</p>
                            @endif

                            @if (! empty($settings['last_copy_at']))
                                <div class="mt-1 border-t border-line/60 pt-1 text-xs">
                                    <span class="font-medium text-ink">Última cópia automática:</span>
                                    @if ($settings['last_copy_status'] === 'ok')
                                        <span class="text-grn7 font-medium">Sucesso</span>
                                    @else
                                        <span class="text-red7 font-medium">Falha</span>
                                    @endif
                                    <span class="text-ink-soft">({{ $settings['last_copy_at'] }}) - {{ $settings['last_copy_message'] }}</span>
                                </div>
                            @endif
                        </div>

                        <div class="flex items-center gap-2">
                            <form action="{{ route('backup.extra.test') }}" method="POST">
                                @csrf
                                <input type="hidden" name="extra_destination_path" value="{{ $settings['extra_destination_path'] }}" />
                                <x-button variant="secondary" type="submit" size="sm">
                                    Testar destino
                                </x-button>
                            </form>

                            <form action="{{ route('backup.extra.remove') }}" method="POST" onsubmit="return confirm('Deseja remover o destino extra configurado?')">
                                @csrf
                                @method('DELETE')
                                <button type="submit" class="text-xs font-medium text-red6 hover:text-red7 hover:underline">
                                    Remover
                                </button>
                            </form>
                        </div>
                    </div>
                @endif
            </div>
        </x-card>
    </div>
</x-layout>
