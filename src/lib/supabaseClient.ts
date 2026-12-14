import { createClient } from '@supabase/supabase-js';

const supabaseUrl = import.meta.env.VITE_SUPABASE_URL as string;
const supabaseAnonKey = import.meta.env.VITE_SUPABASE_ANON_KEY as string;

if (!supabaseUrl || !supabaseAnonKey) {
  throw new Error('Faltan las variables de entorno de Supabase. Revisa el archivo .env');
}

export const supabase = createClient(supabaseUrl, supabaseAnonKey, {
  auth: {
    persistSession: true,
    autoRefreshToken: true,
    detectSessionInUrl: true,
  },
  realtime: {
    params: {
      eventsPerSecond: 10,
    },
  },
});

// ── Tipos de base de datos ─────────────────────────────────────────────────────

export type EstadoCita = 'espera' | 'lavando' | 'listo' | 'cancelado';

export type TipoVehiculo = 'turismo' | 'suv' | 'monovolumen' | 'furgoneta';

export interface Cliente {
  id: string;
  nombre: string;
  apellidos: string;
  telefono: string;
  email?: string;
  nif?: string;
  direccion?: string;
  ciudad?: string;
  codigo_postal?: string;
  notas?: string;
  created_at: string;
}

export interface Vehiculo {
  id: string;
  cliente_id: string;
  matricula: string;
  marca: string;
  modelo: string;
  color?: string;
  tipo: TipoVehiculo;
  created_at: string;
  clientes?: Cliente;
}

export interface Servicio {
  id: string;
  nombre: string;
  descripcion?: string;
  duracion_minutos: number;
  precio_turismo: number;
  precio_suv: number;
  precio_monovolumen: number;
  precio_furgoneta: number;
  activo: boolean;
}

export interface Cita {
  id: string;
  cliente_id: string;
  vehiculo_id: string;
  servicio_id: string;
  fecha: string;
  hora: string;
  estado: EstadoCita;
  precio_final?: number;
  notas?: string;
  origen?: string | null;
  created_at: string;
  updated_at: string;
  clientes?: Cliente;
  vehiculos?: Vehiculo;
  servicios?: Servicio;
}

export interface Negocio {
  id: string;
  razon_social: string;
  nombre_comercial: string;
  nif: string;
  domicilio: string;
  codigo_postal?: string;
  ciudad: string;
  provincia: string;
  telefono?: string;
  whatsapp?: string;
  instagram?: string;
  logo_url?: string;
  serie_factura: string;
  created_at: string;
  updated_at: string;
}

export interface Factura {
  id: string;
  numero: string;
  cita_id: string;
  cliente_id: string;
  base_imponible: number;
  iva: number;
  total: number;
  estado: 'borrador' | 'emitida' | 'pagada';
  pdf_url?: string;
  fecha_emision: string;
  created_at: string;
  // Snapshot del emisor en el momento de la emisión — nunca cambiar tras emitir
  emisor_razon_social?: string | null;
  emisor_nombre_comercial?: string | null;
  emisor_nif?: string | null;
  emisor_domicilio?: string | null;
  serie?: string | null;
  clientes?: Cliente;
  citas?: Cita;
}
