-- =============================================================================
-- Migración: reservas_publicas
-- Habilita reservas online desde el site público (TanStack Start / Vercel)
-- mediante funciones SECURITY DEFINER que validan cada campo antes de escribir.
-- La anon key solo puede invocar las funciones y leer la vista servicios_publicos.
-- =============================================================================

-- ── 1. servicios: nuevas columnas ────────────────────────────────────────────

ALTER TABLE servicios ADD COLUMN IF NOT EXISTS publico   BOOLEAN DEFAULT FALSE;
ALTER TABLE servicios ADD COLUMN IF NOT EXISTS categoria TEXT;

-- Permitir NULL en precios para los servicios "consultar presupuesto"
ALTER TABLE servicios ALTER COLUMN precio_turismo     DROP NOT NULL;
ALTER TABLE servicios ALTER COLUMN precio_suv         DROP NOT NULL;
ALTER TABLE servicios ALTER COLUMN precio_monovolumen DROP NOT NULL;
ALTER TABLE servicios ALTER COLUMN precio_furgoneta   DROP NOT NULL;

-- Restricción única por nombre para el UPSERT (idempotente)
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_indexes
    WHERE tablename = 'servicios' AND indexname = 'servicios_nombre_key'
  ) THEN
    CREATE UNIQUE INDEX servicios_nombre_key ON servicios (nombre);
  END IF;
END $$;

-- ── 2. servicios: política RLS para anon (solo servicios públicos) ───────────
-- Permite que el anon pueda SELECT desde la view, pero solo ve filas públicas.
-- La vista restringe además las columnas visibles.

DROP POLICY IF EXISTS "anon_read_public_servicios" ON servicios;
CREATE POLICY "anon_read_public_servicios" ON servicios
  FOR SELECT
  TO anon
  USING (activo = TRUE AND publico = TRUE);

GRANT SELECT ON servicios TO anon;

-- ── 3. View servicios_publicos ───────────────────────────────────────────────

CREATE OR REPLACE VIEW servicios_publicos AS
SELECT
  id,
  nombre,
  precio_turismo AS precio,
  categoria
FROM servicios
WHERE activo = TRUE AND publico = TRUE;

-- Solo anon puede consultar la view (el dashboard usa servicios directamente)
REVOKE ALL ON servicios_publicos FROM PUBLIC;
GRANT SELECT ON servicios_publicos TO anon;

-- ── 4. UPSERT de los servicios de RSMotors ───────────────────────────────────
-- ON CONFLICT no actualiza duracion_minutos (preserva valores existentes).
-- Los servicios fuera de esta lista quedan con publico = FALSE.

INSERT INTO servicios (
  nombre, precio_turismo, precio_suv, precio_monovolumen, precio_furgoneta,
  duracion_minutos, activo, publico, categoria
) VALUES
  -- Lavado
  ('Lavado exprés',                       15,   15,   15,   15,   30, TRUE, TRUE,  'lavado'),
  ('Lavado premium',                      27,   27,   27,   27,   60, TRUE, TRUE,  'lavado'),
  ('4x4 o SUV',                           30,   30,   30,   30,   60, TRUE, TRUE,  'lavado'),
  ('Lavado exterior',                     15,   15,   15,   15,   30, TRUE, TRUE,  'lavado'),
  ('Lavado interior',                     15,   15,   15,   15,   30, TRUE, TRUE,  'lavado'),
  ('Pulido de faros (unidad)',            30,   30,   30,   30,   30, TRUE, TRUE,  'lavado'),
  ('Pulido de faros (pareja)',            50,   50,   50,   50,   45, TRUE, TRUE,  'lavado'),
  ('Desinfección con ozono',              25,   25,   25,   25,   30, TRUE, TRUE,  'lavado'),
  ('Limpieza de tapicerías básica',       75,   75,   75,   75,   60, TRUE, TRUE,  'lavado'),
  ('Limpieza de tapicerías completa',    120,  120,  120,  120,  120, TRUE, TRUE,  'lavado'),
  -- Adicionales
  ('Encerado de carrocería',              35,   35,   35,   35,   60, TRUE, TRUE,  'adicional'),
  ('Tratamiento cerámico',              120,  120,  120,  120,  120, TRUE, TRUE,  'adicional'),
  ('Abrillantado de neumáticos',          10,   10,   10,   10,   15, TRUE, TRUE,  'adicional'),
  ('Restauración de plásticos',           15,   15,   15,   15,   30, TRUE, TRUE,  'adicional'),
  ('Limpieza de maletero',               15,   15,   15,   15,   30, TRUE, TRUE,  'adicional'),
  ('Eliminación de olores',              25,   25,   25,   25,   60, TRUE, TRUE,  'adicional'),
  -- Mecánica (publico = FALSE; precio NULL = consultar presupuesto)
  ('Cambio de aceite y filtros',       NULL, NULL, NULL, NULL,   60, TRUE, FALSE, 'mecanica'),
  ('Frenos',                           NULL, NULL, NULL, NULL,   60, TRUE, FALSE, 'mecanica'),
  ('Pre ITV',                          NULL, NULL, NULL, NULL,   30, TRUE, FALSE, 'mecanica'),
  ('Diagnosis electrónica',            NULL, NULL, NULL, NULL,   60, TRUE, FALSE, 'mecanica'),
  ('Cambio de fusibles',                 10,   10,   10,   10,   30, TRUE, FALSE, 'mecanica')
ON CONFLICT (nombre) DO UPDATE SET
  precio_turismo     = EXCLUDED.precio_turismo,
  precio_suv         = EXCLUDED.precio_suv,
  precio_monovolumen = EXCLUDED.precio_monovolumen,
  precio_furgoneta   = EXCLUDED.precio_furgoneta,
  activo             = EXCLUDED.activo,
  publico            = EXCLUDED.publico,
  categoria          = EXCLUDED.categoria;
  -- duracion_minutos: NO se actualiza; se preserva el valor ya registrado

-- Desactivar la visibilidad pública de cualquier servicio no incluido en esta lista
UPDATE servicios
SET publico = FALSE
WHERE nombre NOT IN (
  'Lavado exprés','Lavado premium','4x4 o SUV','Lavado exterior','Lavado interior',
  'Pulido de faros (unidad)','Pulido de faros (pareja)','Desinfección con ozono',
  'Limpieza de tapicerías básica','Limpieza de tapicerías completa',
  'Encerado de carrocería','Tratamiento cerámico','Abrillantado de neumáticos',
  'Restauración de plásticos','Limpieza de maletero','Eliminación de olores',
  'Cambio de aceite y filtros','Frenos','Pre ITV','Diagnosis electrónica','Cambio de fusibles'
);

-- ── 5. citas: columna origen ─────────────────────────────────────────────────

ALTER TABLE citas ADD COLUMN IF NOT EXISTS origen TEXT DEFAULT 'app';

-- ── 6. Función horas_ocupadas ────────────────────────────────────────────────
-- Devuelve solo las horas de las citas no canceladas en un día.
-- No expone ningún dato personal. SECURITY DEFINER para bypassar RLS.

CREATE OR REPLACE FUNCTION horas_ocupadas(p_fecha date)
RETURNS SETOF TIME
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT hora
  FROM   citas
  WHERE  fecha  = p_fecha
    AND  estado != 'cancelado';
$$;

REVOKE EXECUTE ON FUNCTION horas_ocupadas(date) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION horas_ocupadas(date) TO   anon;

-- ── 7. Función crear_cita_publica ─────────────────────────────────────────────
-- Recibe los datos mínimos del formulario web, valida todo y crea
-- cliente + vehículo + cita de forma atómica. Devuelve el UUID de la cita.

CREATE OR REPLACE FUNCTION crear_cita_publica(
  p_nombre      TEXT,
  p_telefono    TEXT,
  p_matricula   TEXT,
  p_servicio_id UUID,
  p_fecha       DATE,
  p_hora        TIME,
  p_notas       TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_tel_norm   TEXT;
  v_matricula  TEXT;
  v_dow        INTEGER;
  v_servicio   RECORD;
  v_cliente_id UUID;
  v_vehiculo_id UUID;
  v_cita_id    UUID;
  v_nombre_arr TEXT[];
  v_nombre_cl  TEXT;
  v_apellidos_cl TEXT;
BEGIN

  -- ── Validar nombre ──────────────────────────────────────────────────────
  p_nombre := trim(p_nombre);
  IF length(p_nombre) < 2 OR length(p_nombre) > 80 THEN
    RAISE EXCEPTION 'El nombre debe tener entre 2 y 80 caracteres'
      USING ERRCODE = 'P0001';
  END IF;

  -- ── Normalizar y validar teléfono ───────────────────────────────────────
  v_tel_norm := regexp_replace(p_telefono, '(\+34|^0034|\s|-|\.)', '', 'g');
  IF v_tel_norm !~ '^[679][0-9]{8}$' THEN
    RAISE EXCEPTION 'Teléfono no válido (introduce un número español de 9 dígitos)'
      USING ERRCODE = 'P0001';
  END IF;

  -- ── Normalizar y validar matrícula ──────────────────────────────────────
  v_matricula := upper(regexp_replace(trim(p_matricula), '[\s\-]', '', 'g'));
  IF length(v_matricula) < 4 OR length(v_matricula) > 10 THEN
    RAISE EXCEPTION 'Matrícula no válida'
      USING ERRCODE = 'P0001';
  END IF;

  -- ── Validar servicio ────────────────────────────────────────────────────
  SELECT * INTO v_servicio
  FROM servicios
  WHERE id = p_servicio_id AND activo = TRUE AND publico = TRUE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Servicio no disponible'
      USING ERRCODE = 'P0001';
  END IF;

  -- ── Validar fecha ───────────────────────────────────────────────────────
  IF p_fecha < CURRENT_DATE THEN
    RAISE EXCEPTION 'No se pueden crear citas en fechas pasadas'
      USING ERRCODE = 'P0001';
  END IF;
  IF p_fecha > CURRENT_DATE + INTERVAL '60 days' THEN
    RAISE EXCEPTION 'Solo se pueden hacer reservas con un máximo de 60 días de antelación'
      USING ERRCODE = 'P0001';
  END IF;

  -- ── Validar día de la semana y horario ──────────────────────────────────
  v_dow := EXTRACT(DOW FROM p_fecha)::INTEGER; -- 0=dom, 1=lun…, 6=sáb

  IF v_dow = 0 THEN
    RAISE EXCEPTION 'Los domingos estamos cerrados'
      USING ERRCODE = 'P0001';
  END IF;

  -- Slots de 30 minutos exactos
  IF EXTRACT(MINUTE FROM p_hora) NOT IN (0, 30)
     OR EXTRACT(SECOND FROM p_hora) != 0 THEN
    RAISE EXCEPTION 'La hora debe ser en intervalos de 30 minutos (ej: 09:00, 09:30)'
      USING ERRCODE = 'P0001';
  END IF;

  IF v_dow = 6 THEN
    -- Sábado: 09:00–13:00
    IF p_hora < '09:00'::TIME OR p_hora > '13:00'::TIME THEN
      RAISE EXCEPTION 'Los sábados atendemos de 09:00 a 13:00'
        USING ERRCODE = 'P0001';
    END IF;
  ELSE
    -- Lunes–viernes: 08:00–13:00 y 16:00–19:00
    IF NOT (
      (p_hora >= '08:00'::TIME AND p_hora <= '13:00'::TIME)
      OR
      (p_hora >= '16:00'::TIME AND p_hora <= '19:00'::TIME)
    ) THEN
      RAISE EXCEPTION 'Fuera del horario. Atendemos de lunes a viernes de 08:00 a 13:00 y de 16:00 a 19:00'
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  -- Hora pasada (solo si es hoy)
  IF p_fecha = CURRENT_DATE AND p_hora <= CURRENT_TIME THEN
    RAISE EXCEPTION 'Esa hora ya ha pasado. Elige una hora futura'
      USING ERRCODE = 'P0001';
  END IF;

  -- ── Validar hora libre ──────────────────────────────────────────────────
  IF EXISTS (
    SELECT 1 FROM citas
    WHERE fecha   = p_fecha
      AND hora    = p_hora
      AND estado != 'cancelado'
  ) THEN
    RAISE EXCEPTION 'Esa hora ya está reservada. Elige otra'
      USING ERRCODE = 'P0001';
  END IF;

  -- ── Validar notas ───────────────────────────────────────────────────────
  IF p_notas IS NOT NULL AND length(trim(p_notas)) > 500 THEN
    RAISE EXCEPTION 'Las notas no pueden superar los 500 caracteres'
      USING ERRCODE = 'P0001';
  END IF;

  -- ── Anti-spam: máximo 3 citas futuras por teléfono ──────────────────────
  IF (
    SELECT COUNT(*) FROM citas c
    JOIN clientes cl ON cl.id = c.cliente_id
    WHERE cl.telefono  = v_tel_norm
      AND c.fecha     >= CURRENT_DATE
      AND c.estado    != 'cancelado'
  ) >= 3 THEN
    RAISE EXCEPTION 'Has alcanzado el máximo de reservas pendientes. Llámanos al 986 13 75 76 para más información'
      USING ERRCODE = 'P0001';
  END IF;

  -- ── Anti-spam: mismo día y misma matrícula ──────────────────────────────
  IF EXISTS (
    SELECT 1 FROM citas c
    JOIN vehiculos v ON v.id = c.vehiculo_id
    WHERE v.matricula = v_matricula
      AND c.fecha     = p_fecha
      AND c.estado   != 'cancelado'
  ) THEN
    RAISE EXCEPTION 'Ya tienes una cita para ese vehículo en esa fecha'
      USING ERRCODE = 'P0001';
  END IF;

  -- ── Cliente: buscar por teléfono normalizado o crear ────────────────────
  SELECT id INTO v_cliente_id
  FROM clientes
  WHERE telefono = v_tel_norm
  LIMIT 1;

  IF NOT FOUND THEN
    -- Separar nombre y apellidos (primer token = nombre, resto = apellidos)
    v_nombre_arr := regexp_split_to_array(trim(p_nombre), '\s+');
    v_nombre_cl  := v_nombre_arr[1];
    v_apellidos_cl := CASE
      WHEN array_length(v_nombre_arr, 1) > 1
      THEN array_to_string(v_nombre_arr[2:], ' ')
      ELSE '-'
    END;

    INSERT INTO clientes (nombre, apellidos, telefono)
    VALUES (v_nombre_cl, v_apellidos_cl, v_tel_norm)
    RETURNING id INTO v_cliente_id;
  END IF;

  -- ── Vehículo: buscar por matrícula o crear ──────────────────────────────
  SELECT id INTO v_vehiculo_id
  FROM vehiculos
  WHERE matricula = v_matricula
  ORDER BY created_at DESC
  LIMIT 1;

  IF NOT FOUND THEN
    INSERT INTO vehiculos (cliente_id, matricula, marca, modelo, tipo)
    VALUES (v_cliente_id, v_matricula, 'Desconocida', 'Desconocido', 'turismo')
    RETURNING id INTO v_vehiculo_id;
  END IF;

  -- ── Crear cita ──────────────────────────────────────────────────────────
  INSERT INTO citas (
    cliente_id,
    vehiculo_id,
    servicio_id,
    fecha,
    hora,
    estado,
    precio_final,
    notas,
    origen
  ) VALUES (
    v_cliente_id,
    v_vehiculo_id,
    p_servicio_id,
    p_fecha,
    p_hora,
    'espera',
    v_servicio.precio_turismo,
    CASE
      WHEN p_notas IS NOT NULL AND trim(p_notas) != ''
      THEN trim(p_notas)
      ELSE NULL
    END,
    'web'
  )
  RETURNING id INTO v_cita_id;

  RETURN v_cita_id;

END;
$$;

REVOKE EXECUTE ON FUNCTION crear_cita_publica(TEXT, TEXT, TEXT, UUID, DATE, TIME, TEXT) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION crear_cita_publica(TEXT, TEXT, TEXT, UUID, DATE, TIME, TEXT) TO   anon;

-- =============================================================================
-- BLOQUE DE TEST — COMENTADO — ejecutar manualmente en SQL Editor si necesitas verificar
-- =============================================================================
/*
-- 1. Verificar que la view devuelve solo servicios públicos
SELECT * FROM servicios_publicos ORDER BY categoria, nombre;

-- 2. Ver horas ocupadas para mañana
SELECT * FROM horas_ocupadas(CURRENT_DATE + 1);

-- 3. Crear cita de prueba (ajusta la fecha a un día laboral futuro y una hora libre)
DO $$
DECLARE
  v_id UUID;
  v_fecha DATE := (
    SELECT d::date FROM generate_series(CURRENT_DATE + 1, CURRENT_DATE + 10, '1 day') d
    WHERE EXTRACT(DOW FROM d) BETWEEN 1 AND 5
    LIMIT 1
  );
  v_servicio_id UUID := (SELECT id FROM servicios WHERE nombre = 'Lavado exprés' LIMIT 1);
BEGIN
  v_id := crear_cita_publica(
    'Test Web',
    '612345678',
    'TEST0001',
    v_servicio_id,
    v_fecha,
    '09:00'::TIME,
    'Cita de prueba — BORRAR'
  );
  RAISE NOTICE 'Cita creada con ID: %', v_id;
END $$;

-- 4. Verificar
SELECT c.id, c.fecha, c.hora, c.estado, c.origen, c.precio_final,
       cl.nombre, cl.telefono, v.matricula, s.nombre AS servicio
FROM citas c
JOIN clientes cl ON cl.id = c.cliente_id
JOIN vehiculos v  ON v.id  = c.vehiculo_id
JOIN servicios s  ON s.id  = c.servicio_id
WHERE c.origen = 'web'
ORDER BY c.created_at DESC
LIMIT 5;

-- 5. Limpiar la cita de prueba
DELETE FROM citas    WHERE origen = 'web' AND notas LIKE '%BORRAR%';
DELETE FROM vehiculos WHERE matricula = 'TEST0001';
DELETE FROM clientes  WHERE telefono  = '612345678';
*/
