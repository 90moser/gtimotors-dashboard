# Reservas Públicas — RSMotors

**Data:** 2026-12-14 (rev. ajustes)  
**Branch:** `claude/review-roadmap-46n3B`  
**Migração:** `supabase/migrations/20261209000000_reservas_publicas.sql`  
**Estado:** ✅ Migração já executada em produção em 14/12/2026

---

## 1. Análise do schema atual

### Tabela `clientes`
| Coluna | Tipo | Notas |
|--------|------|-------|
| id | uuid | PK DEFAULT gen_random_uuid() |
| nombre | text | NOT NULL |
| apellidos | text | NOT NULL |
| telefono | text | NOT NULL — chave de lookup |
| email | text | nullable |
| nif, direccion, ciudad, codigo_postal, notas | text | nullable |
| created_at | timestamptz | |

### Tabela `vehiculos`
| Coluna | Tipo | Notas |
|--------|------|-------|
| id | uuid | PK |
| cliente_id | uuid | FK → clientes.id |
| matricula | text | NOT NULL — chave de lookup |
| marca, modelo | text | NOT NULL |
| color | text | nullable |
| tipo | text | NOT NULL — turismo \| suv \| monovolumen \| furgoneta |
| created_at | timestamptz | |

### Tabela `servicios`
| Coluna | Tipo | Notas |
|--------|------|-------|
| id | uuid | PK |
| nombre | text | NOT NULL — chave única adicionada pela migração |
| descripcion | text | nullable |
| duracion_minutos | int | NOT NULL |
| precio_turismo/suv/monovolumen/furgoneta | numeric | nullable após migração |
| activo | boolean | NOT NULL |
| **publico** | boolean | **NOVO** DEFAULT false |
| **categoria** | text | **NOVO** — lavado \| adicional \| mecanica |

### Tabela `citas`
| Coluna | Tipo | Notas |
|--------|------|-------|
| id | uuid | PK |
| cliente_id / vehiculo_id / servicio_id | uuid | FKs |
| fecha | date | NOT NULL |
| hora | time | NOT NULL |
| estado | text | NOT NULL — `espera` \| `lavando` \| `listo` \| **`cancelado`** |
| precio_final | numeric | nullable |
| notas | text | nullable |
| **origen** | text | **NOVO** DEFAULT `'app'` — valores: `'app'` \| `'web'` |
| created_at, updated_at | timestamptz | |

**Valor de estado cancelado confirmado:** `'cancelado'` (usado em todas as funções e no trigger).

### Como o app cria uma cita hoje (`NuevaCitaDialog`)
1. Busca cliente por `telefono` → se não existir, cria com `{nombre, apellidos, telefono, email}`
2. Busca veículo por `cliente_id` → se não existir, cria com `{cliente_id, matricula (uppercase), marca, modelo, tipo, color}`
3. Insere cita: `{cliente_id, vehiculo_id, servicio_id, fecha, hora, estado:'espera', precio_final, notas}`

A função `crear_cita_publica` replica esta lógica, com validação extra e `origen='web'`.

### Políticas RLS existentes para anon

Para listar todas as políticas anon activas antes de executar a migração:

```sql
SELECT schemaname, tablename, policyname, cmd, roles, qual
FROM pg_policies
WHERE 'anon' = ANY(roles::text[]::name[])
ORDER BY tablename;
```

**Ação:** se existirem políticas `SELECT` ou `INSERT` sobre `citas`, `clientes` ou `vehiculos` para `anon` (criadas para a landing GTI), podem ser removidas após validar que `crear_cita_publica` funciona.

### Verificar duplicados ANTES de executar a migração

A query abaixo está também no bloco de test comentado no SQL. Executar **antes** de aplicar a migração:

```sql
SELECT fecha, hora, COUNT(*) AS total, array_agg(id ORDER BY created_at) AS ids
FROM citas
WHERE estado != 'cancelado'
GROUP BY fecha, hora
HAVING COUNT(*) > 1
ORDER BY fecha, hora;
```

Se retornar linhas, o trigger vai impedir futuros duplicados mas **não apaga os existentes** (por design). Revisar manualmente se necessário.

---

## 2. Ordem de execução da migração

Executar **uma única vez** no Supabase Dashboard → SQL Editor:

```
supabase/migrations/20261209000000_reservas_publicas.sql
```

A migração é idempotente — pode ser re-executada sem danos.

**Passos internos (ordem automática no ficheiro):**
1. `ALTER TABLE servicios ADD COLUMN publico / categoria`
2. `ALTER TABLE servicios ALTER COLUMN precio_* DROP NOT NULL` (permite NULL = "consultar")
3. `CREATE UNIQUE INDEX servicios_nombre_key` (para o UPSERT)
4. `CREATE POLICY anon_read_public_servicios` em servicios + `GRANT SELECT TO anon`
5. `CREATE VIEW servicios_publicos` + `GRANT SELECT TO anon`
6. UPSERT dos 21 serviços RSMotors
7. `UPDATE servicios SET publico=FALSE` para serviços fora da lista
8. `ALTER TABLE citas ADD COLUMN origen`
9. `CREATE FUNCTION citas_no_duplicar_horario` + `CREATE TRIGGER` em citas
10. `CREATE FUNCTION horas_ocupadas`
11. `CREATE FUNCTION es_dia_reserva_online` (auxiliar, IMMUTABLE)
12. `CREATE FUNCTION crear_cita_publica`

**Verificação pós-migração:**
```sql
-- 16 serviços (lavado + adicional; mecânica ficou publico=FALSE)
SELECT nombre, precio, categoria FROM servicios_publicos ORDER BY categoria, nombre;

-- Trigger criado
SELECT tgname, tgenabled FROM pg_trigger WHERE tgrelid = 'citas'::regclass;

-- Teste de criação (ver bloco comentado no final do ficheiro de migração)
```

---

## 3. Regras de dias e horários

### Dias aceites para reserva online
| Dia | Reserva online | Nota |
|-----|---------------|------|
| Segunda | ❌ | Reservado para frota Enterprise |
| **Terça** | ✅ | |
| **Quarta** | ✅ | |
| **Quinta** | ✅ | |
| **Sexta** | ✅ | |
| Sábado | ❌ | Reservado para frota Enterprise |
| Domingo | ❌ | Fechado |

**Mensagens por caso:**
- Domingo: `"Los domingos estamos cerrados"`
- Segunda / Sábado: `"Los lunes y sábados no hay reservas online. Escríbenos por WhatsApp al 665 05 86 33"`

**A equipa pode agendar nesses dias normalmente no dashboard interno** — a restrição é só para a reserva online.

### Horário de reserva online (Ter–Sex)
| Período | Slots válidos (30 em 30 min) |
|---------|------------------------------|
| Manhã | 08:00, 08:30, 09:00, … 12:00, **12:30** |
| Tarde | 16:00, 16:30, 17:00, … 18:00, **18:30** |

Implementação: `p_hora >= '08:00' AND p_hora < '13:00'` e `p_hora >= '16:00' AND p_hora < '19:00'`  
(< em vez de <= exclui os slots 13:00 e 19:00)

### Trigger: uma cita por horário (app + site)
O trigger `trg_citas_no_duplicar_horario` actua em **todos** os inserts e updates da coluna `fecha`, `hora` ou `estado` em `citas`, independentemente da origem (app ou site). Usa `pg_advisory_xact_lock` para serializar reservas simultâneas no mesmo slot.

```
BEFORE INSERT OR UPDATE OF fecha, hora, estado ON citas
Erro: "Ese horario ya tiene una cita"  ERRCODE P0001
```

---

## 4. Assinaturas para o site público

### View `servicios_publicos`
```ts
const { data } = await supabase.from('servicios_publicos').select('*')
// { id: string, nombre: string, precio: number | null, categoria: 'lavado' | 'adicional' | 'mecanica' }
```

### Função `horas_ocupadas`
```ts
const { data } = await supabase.rpc('horas_ocupadas', { p_fecha: '2027-01-21' })
// string[] — ex: ["09:00:00", "10:30:00"] — comparar com .slice(0,5)
```

### Função `crear_cita_publica`
```ts
const { data, error } = await supabase.rpc('crear_cita_publica', {
  p_nombre:      'María García López',
  p_telefono:    '612345678',       // aceita +34612345678, 0034612345678, espaços e hífens
  p_matricula:   '1234ABC',         // normalizado internamente: maiúsculas, sem espaços/hífens
  p_servicio_id: 'uuid-do-servicio',
  p_fecha:       '2027-01-21',      // YYYY-MM-DD, Ter–Sex, entre hoje e hoje+60 dias (Madrid)
  p_hora:        '09:30',           // HH:MM, 30 em 30 min, dentro do horário
  p_notas:       'Preferencia mañana', // opcional, máx 500 chars
})
// Sucesso: data = uuid da cita criada
// Erro: error.message contém a mensagem em espanhol para mostrar ao cliente
```

**Erros possíveis (ERRCODE `P0001`, mensagem legível):**
| Mensagem | Causa |
|----------|-------|
| `El nombre debe tener entre 2 y 80 caracteres` | Validação de nome |
| `Teléfono no válido (introduce un número español de 9 dígitos)` | Formato inválido |
| `Matrícula no válida` | <4 ou >10 caracteres após normalização |
| `Servicio no disponible` | UUID inválido, inativo ou publico=FALSE |
| `No se pueden crear citas en fechas pasadas` | Fecha < hoje (Madrid) |
| `Solo se pueden hacer reservas con un máximo de 60 días de antelación` | Fecha > hoje+60 (Madrid) |
| `Los domingos estamos cerrados` | Domingo |
| `Los lunes y sábados no hay reservas online. Escríbenos por WhatsApp al 665 05 86 33` | Segunda ou Sábado |
| `La hora debe ser en intervalos de 30 minutos (ej: 09:00, 09:30)` | Minutos ≠ 0 ou 30 |
| `Fuera del horario. Atendemos de martes a viernes de 08:00 a 12:30 y de 16:00 a 18:30` | Fora do horário |
| `Esa hora ya ha pasado. Elige una hora futura` | Hora no passado (hoje, Madrid) |
| `Esa hora ya está reservada. Elige otra` | Conflito de horário (pre-flight) |
| `Ese horario ya tiene una cita` | Conflito de horário detectado pelo trigger (race condition) |
| `Las notas no pueden superar los 500 caracteres` | Notas demasiado longas |
| `Has alcanzado el máximo de reservas pendientes. Llámanos al 986 13 75 76 para más información` | Anti-spam: ≥3 citas futuras |
| `Ya tienes una cita para ese vehículo en esa fecha` | Anti-spam: mesmo dia+matrícula |

**Comportamento com dados existentes:**
- Cliente encontrado por telefone → reutiliza (nome não sobrescrito)
- Veículo encontrado por matrícula → reutiliza
- Novo cliente → nombre/apellidos separados pelo primeiro espaço; apellidos = `'-'` se só um token
- Novo veículo → `marca='Desconocida'`, `modelo='Desconocido'`, `tipo='turismo'`

**Fuso horário:** todas as validações de data/hora usam `now() AT TIME ZONE 'Europe/Madrid'`.

---

## 5. Alterações no dashboard

| Ficheiro | Alteração |
|---------|-----------|
| `src/lib/supabaseClient.ts` | `origen?: string \| null` em `Cita` |
| `src/pages/AgendaPage.tsx` | Badge "Web" (ícone globo, cor sky-400) nas citas com `origen='web'` |
| `src/components/agenda/NuevaCitaDialog.tsx` | `catch` mostra a mensagem específica do trigger quando `code === 'P0001'` |

**Nota sobre Segunda e Sábado no app:** a restrição de dias é **só** para a reserva online. O `NuevaCitaDialog` continua a permitir agendar em qualquer dia — a equipa agenda a frota Enterprise nesses dias normalmente. O trigger não bloqueia por dia, só por slot duplicado.

---

## 6. Edge Functions — sem alterações necessárias

O webhook `whatsapp-confirmacion` dispara por INSERT em `citas`. Uma cita criada por `crear_cita_publica` tem `estado='espera'` e dispara o mesmo evento — funciona automaticamente.

**Verificar:** Supabase Dashboard → Database → Webhooks → `whatsapp-confirmacion` aponta para INSERT em `citas`.

---

## 7. Checklist pós-deploy

- [ ] Query de duplicados (bloco A do test) → sem surpresas
- [ ] Executar `20261209000000_reservas_publicas.sql` no SQL Editor
- [ ] `SELECT * FROM servicios_publicos;` → 16 serviços (lavado + adicional)
- [ ] Trigger `trg_citas_no_duplicar_horario` presente em `pg_trigger`
- [ ] Teste `crear_cita_publica` (bloco D) com data Ter–Sex futura
- [ ] Confirmar que o webhook `whatsapp-confirmacion` dispara na cita de teste
- [ ] Badge "Web" visível na Agenda para a cita de teste
- [ ] Listar e rever políticas RLS legadas para `anon`
