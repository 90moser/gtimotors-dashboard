# Reservas Públicas — RSMotors

**Data:** 2026-12-09  
**Branch:** `claude/review-roadmap-46n3B`  
**Migração:** `supabase/migrations/20261209000000_reservas_publicas.sql`

---

## 1. Análise do schema atual

### Tabela `clientes`
| Coluna | Tipo | Notas |
|--------|------|-------|
| id | uuid | PK DEFAULT gen_random_uuid() |
| nombre | text | NOT NULL |
| apellidos | text | NOT NULL |
| telefono | text | NOT NULL — usado como chave de lookup |
| email | text | nullable |
| nif | text | nullable |
| direccion | text | nullable |
| ciudad | text | nullable |
| codigo_postal | text | nullable |
| notas | text | nullable |
| created_at | timestamptz | |

### Tabela `vehiculos`
| Coluna | Tipo | Notas |
|--------|------|-------|
| id | uuid | PK |
| cliente_id | uuid | FK → clientes.id |
| matricula | text | NOT NULL — chave de lookup |
| marca | text | NOT NULL |
| modelo | text | NOT NULL |
| color | text | nullable |
| tipo | text | NOT NULL — enum: turismo \| suv \| monovolumen \| furgoneta |
| created_at | timestamptz | |

### Tabela `servicios`
| Coluna | Tipo | Notas |
|--------|------|-------|
| id | uuid | PK |
| nombre | text | NOT NULL — chave única adicionada pela migração |
| descripcion | text | nullable |
| duracion_minutos | int | NOT NULL |
| precio_turismo | numeric | nullable após migração |
| precio_suv | numeric | nullable após migração |
| precio_monovolumen | numeric | nullable após migração |
| precio_furgoneta | numeric | nullable após migração |
| activo | boolean | NOT NULL |
| **publico** | boolean | **NOVO** DEFAULT false |
| **categoria** | text | **NOVO** — lavado \| adicional \| mecanica |

### Tabela `citas`
| Coluna | Tipo | Notas |
|--------|------|-------|
| id | uuid | PK |
| cliente_id | uuid | FK → clientes.id |
| vehiculo_id | uuid | FK → vehiculos.id |
| servicio_id | uuid | FK → servicios.id |
| fecha | date | NOT NULL |
| hora | time | NOT NULL |
| estado | text | NOT NULL — espera \| lavando \| listo \| cancelado |
| precio_final | numeric | nullable |
| notas | text | nullable |
| **origen** | text | **NOVO** DEFAULT 'app' — valores: 'app' \| 'web' |
| created_at | timestamptz | |
| updated_at | timestamptz | |

Valores válidos de `citas.estado`: `'espera'` (inicial), `'lavando'`, `'listo'`, `'cancelado'`.

### Como o app cria uma cita hoje (`NuevaCitaDialog`)
1. Busca cliente por `telefono` → se não existir, cria com `{nombre, apellidos, telefono, email}`
2. Busca veículo por `cliente_id` → se não existir, cria com `{cliente_id, matricula (uppercase), marca, modelo, tipo, color}`
3. Insere cita: `{cliente_id, vehiculo_id, servicio_id, fecha, hora, estado:'espera', precio_final, notas}`

A função `crear_cita_publica` replica exatamente esta lógica, com validação extra e `origen='web'`.

### Políticas RLS existentes para anon

Não tenho acesso direto ao banco neste momento. Para listar todas as políticas anon activas, executa no SQL Editor:

```sql
SELECT schemaname, tablename, policyname, cmd, roles, qual
FROM pg_policies
WHERE 'anon' = ANY(roles::text[]::name[])
ORDER BY tablename;
```

**Ação:** se existirem políticas `SELECT` ou `INSERT` sobre `citas`, `clientes` ou `vehiculos` para o role `anon` (criadas para a landing GTI), podem ser removidas com segurança após validar que a nova função `crear_cita_publica` funciona.

---

## 2. Ordem de execução da migração

Executar **uma única vez** no Supabase Dashboard → SQL Editor:

```
supabase/migrations/20261209000000_reservas_publicas.sql
```

A migração é idempotente — pode ser re-executada sem danos.

**Passos internos (ordem automática no ficheiro):**
1. `ALTER TABLE servicios ADD COLUMN publico / categoria`
2. `ALTER TABLE servicios ALTER COLUMN precio_* DROP NOT NULL`
3. `CREATE UNIQUE INDEX servicios_nombre_key` (para o UPSERT)
4. `CREATE POLICY anon_read_public_servicios` em servicios
5. `GRANT SELECT ON servicios TO anon`
6. `CREATE VIEW servicios_publicos`
7. `GRANT SELECT ON servicios_publicos TO anon`
8. UPSERT dos 21 serviços RSMotors
9. `UPDATE servicios SET publico=FALSE` para os serviços fora da lista
10. `ALTER TABLE citas ADD COLUMN origen`
11. `CREATE FUNCTION horas_ocupadas`
12. `CREATE FUNCTION crear_cita_publica`

**Verificação pós-migração:**
```sql
-- Serviços públicos
SELECT nombre, precio, categoria FROM servicios_publicos ORDER BY categoria, nombre;
-- Deve devolver 16 linhas (mecânica ficou publico=FALSE)

-- Horas ocupadas
SELECT * FROM horas_ocupadas(CURRENT_DATE + 1);

-- Teste de criação (ver bloco comentado no final do ficheiro de migração)
```

---

## 3. Assinaturas para o site público

### View `servicios_publicos`
Acessível via API Supabase como qualquer tabela:
```ts
const { data } = await supabase.from('servicios_publicos').select('*')
// Devolve: { id: string, nombre: string, precio: number | null, categoria: string }
```

**Colunas:**
| Campo | Tipo | Descrição |
|-------|------|-----------|
| id | uuid | ID do serviço |
| nombre | text | Nome do serviço |
| precio | numeric \| null | Preço com IVA incluído (null = consultar) |
| categoria | text | `lavado` \| `adicional` \| `mecanica` |

### Função `horas_ocupadas`
```ts
const { data } = await supabase.rpc('horas_ocupadas', { p_fecha: '2027-01-15' })
// Devolve: string[] — ex: ["09:00:00","09:30:00","11:00:00"]
// Comparar com slice(0,5): "09:00"
```

**Parâmetro:** `p_fecha: string` — data no formato `YYYY-MM-DD`  
**Retorno:** array de `TIME` (horas ocupadas, sem dados pessoais)

### Função `crear_cita_publica`
```ts
const { data, error } = await supabase.rpc('crear_cita_publica', {
  p_nombre:      'María García López',
  p_telefono:    '612345678',       // aceita +34612345678, 0034612345678, espaços e hífens
  p_matricula:   '1234ABC',         // normalizado internamente: maiúsculas, sem espaços/hífens
  p_servicio_id: 'uuid-do-servicio',
  p_fecha:       '2027-01-15',      // YYYY-MM-DD, entre hoje e hoje+60 dias
  p_hora:        '09:30',           // HH:MM, intervalos de 30 min, dentro do horário
  p_notas:       'Preferencia mañana', // opcional, máx 500 chars
})
// Sucesso: data = uuid da cita criada
// Erro: error.message contém a mensagem em espanhol para mostrar ao cliente
```

**Erros possíveis (ERRCODE 'P0001', mensagem legível):**
| Mensagem | Causa |
|----------|-------|
| `El nombre debe tener entre 2 y 80 caracteres` | Validação de nome |
| `Teléfono no válido (introduce un número español de 9 dígitos)` | Formato inválido |
| `Matrícula no válida` | <4 ou >10 caracteres após normalização |
| `Servicio no disponible` | UUID inválido, inativo ou publico=FALSE |
| `No se pueden crear citas en fechas pasadas` | Fecha < hoje |
| `Solo se pueden hacer reservas con un máximo de 60 días de antelación` | Fecha > hoje+60 |
| `Los domingos estamos cerrados` | Domingo |
| `La hora debe ser en intervalos de 30 minutos (ej: 09:00, 09:30)` | Minutos ≠ 0 ou 30 |
| `Los sábados atendemos de 09:00 a 13:00` | Sábado fora do horário |
| `Fuera del horario. Atendemos de lunes a viernes de 08:00 a 13:00 y de 16:00 a 19:00` | Semana fora do horário |
| `Esa hora ya ha pasado. Elige una hora futura` | Hora no passado (hoje) |
| `Esa hora ya está reservada. Elige otra` | Conflito de horário |
| `Las notas no pueden superar los 500 caracteres` | Notas demasiado longas |
| `Has alcanzado el máximo de reservas pendientes. Llámanos al 986 13 75 76 para más información` | Anti-spam: ≥3 citas futuras |
| `Ya tienes una cita para ese vehículo en esa fecha` | Anti-spam: mesmo dia+matrícula |

**Horário validado pela função:**
- Lun–Vie: 08:00–13:00 e 16:00–19:00 (slots de 30 em 30 min)
- Sábado: 09:00–13:00
- Domingo: fechado

**Comportamento com dados existentes:**
- Cliente encontrado por telefone → reutiliza (nome não é sobrescrito)
- Veículo encontrado por matrícula → reutiliza
- Novo cliente → cria com nombre/apellidos separados pelo primeiro espaço
- Novo veículo → cria com `marca='Desconocida'`, `modelo='Desconocido'`, `tipo='turismo'` (actualizar internamente quando necessário)

---

## 4. Alterações no dashboard

- **`src/lib/supabaseClient.ts`** — adicionado `origen?: string | null` em `Cita`
- **`src/pages/AgendaPage.tsx`** — badge "Web" (ícone globo, cor sky-400) nas citas com `origen='web'`

---

## 5. Edge Functions — sem alterações necessárias

O webhook `whatsapp-confirmacion` dispara por INSERT em `citas` via Supabase Database Webhooks (ou pg_net). Uma cita criada pela função `crear_cita_publica` tem `estado='espera'` e dispara o mesmo evento INSERT — o webhook funcionará automaticamente.

**Verificar no Supabase Dashboard → Database → Webhooks** que o webhook `whatsapp-confirmacion` aponta para o evento `INSERT` na tabela `citas`. Nenhuma alteração de código necessária.

---

## 6. Checklist pós-deploy

- [ ] Executar `20261209000000_reservas_publicas.sql` no SQL Editor
- [ ] `SELECT * FROM servicios_publicos;` → 16 serviços (lavado + adicional)
- [ ] `SELECT * FROM horas_ocupadas(CURRENT_DATE + 1);` → retorna sem erro
- [ ] Testar `crear_cita_publica` com o bloco comentado no ficheiro SQL
- [ ] Confirmar que o webhook `whatsapp-confirmacion` dispara na nova cita web
- [ ] Verificar que a Agenda mostra o badge "Web" na cita de teste
- [ ] Listar e rever políticas RLS legadas para `anon` (query acima)
