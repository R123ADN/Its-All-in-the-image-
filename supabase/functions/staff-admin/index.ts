// Easy Cab Builder: staff logins, managed from Admin > Users.
// A Supabase Edge Function. It runs on Supabase's servers with the private service key (provided by Supabase automatically,
// never sent to the browser) and only does anything for a signed-in, active Super Admin.
//
// Actions (POST JSON):
//   { action: 'list' }                                                        -> every staff login with email, role and status
//   { action: 'create', name, email, password, role }                         -> new login (email confirmed) + staff record
//   { action: 'update', id, role?, active?, name?, password? }                -> change role, turn access off / on, rename, set a new password
import { createClient } from 'npm:@supabase/supabase-js@2';

const ROLES = ['Super Admin', 'Admin', 'Sales Manager', 'Sales User'];
const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return json({ error: 'Use POST' }, 405);
  try {
    // the private key Supabase gives every function: the classic service_role key, or on newer projects the secret key
    // newer projects: prefer the new secret key (the legacy service_role key may be switched off)
    let serviceKey = '';
    const raw = Deno.env.get('SUPABASE_SECRET_KEYS') || Deno.env.get('SUPABASE_SECRET_KEY') || '';
    if (raw) { try { const j = JSON.parse(raw); serviceKey = typeof j === 'string' ? j : (j.default || Object.values(j)[0] || '') as string; } catch { serviceKey = raw; } }
    if (!serviceKey) serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || '';
    if (!serviceKey) return json({ error: 'The function has no service key. Check Edge Functions > Secrets in Supabase.' }, 500);
    const admin = createClient(Deno.env.get('SUPABASE_URL')!, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });

    // who is asking: must be a signed-in, active Super Admin
    const token = (req.headers.get('Authorization') || '').replace(/^Bearer\s+/i, '');
    const { data: who, error: whoErr } = await admin.auth.getUser(token);
    if (whoErr || !who?.user) return json({ error: 'Please sign in again.' }, 401);
    const { data: me, error: meErr } = await admin.from('staff').select('id, role, active').eq('auth_uid', who.user.id).maybeSingle();
    if (meErr) return json({ error: 'The function could not read the staff list (' + meErr.message + '). Check its service key in Supabase.' }, 500);
    if (!me) return json({ error: 'Your login (' + (who.user.email || '') + ') is not in the staff list.' }, 403);
    if (!me.active || String(me.role).trim() !== 'Super Admin') return json({ error: 'Only a Super Admin can manage staff logins (your role: ' + me.role + (me.active ? '' : ', access turned off') + ').' }, 403);

    const b = await req.json().catch(() => ({}));

    if (b.action === 'list') {
      const { data: rows, error } = await admin.from('staff').select('auth_uid, id, role, active, data');
      if (error) throw error;
      const out = [];
      for (const r of rows || []) {
        const { data: u } = await admin.auth.admin.getUserById(r.auth_uid);
        out.push({ id: r.id, role: r.role, active: r.active, name: r.data?.name || '', email: u?.user?.email || r.data?.email || '', lastSignIn: u?.user?.last_sign_in_at || null, created: u?.user?.created_at || null });
      }
      out.sort((a, b2) => String(a.name).localeCompare(String(b2.name)));
      return json({ staff: out });
    }

    if (b.action === 'create') {
      const name = String(b.name || '').trim(), email = String(b.email || '').trim().toLowerCase(), password = String(b.password || ''), role = ROLES.includes(b.role) ? b.role : 'Sales User';
      if (!name) return json({ error: 'Enter their name.' }, 400);
      if (!/^\S+@\S+\.\S+$/.test(email)) return json({ error: 'Enter a valid email address.' }, 400);
      if (password.length < 8) return json({ error: 'The password needs at least 8 characters.' }, 400);
      const slug = name.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 20) || 'staff';
      const id = 'u-' + slug + '-' + crypto.randomUUID().slice(0, 4);
      const { data: made, error } = await admin.auth.admin.createUser({ email, password, email_confirm: true, user_metadata: { kind: 'staff', name } });
      if (error) return json({ error: /registered|exists/i.test(error.message) ? 'There is already a login with this email. If it is a customer account, use a different email for staff.' : error.message }, 400);
      const { error: e2 } = await admin.from('staff').insert({ auth_uid: made.user.id, id, role, active: true, data: { name, email } });
      if (e2) { await admin.auth.admin.deleteUser(made.user.id); throw e2; }
      return json({ ok: true, staff: { id, name, email, role, active: true } });
    }

    if (b.action === 'update') {
      const { data: row, error } = await admin.from('staff').select('auth_uid, id, role, active, data').eq('id', String(b.id || '')).maybeSingle();
      if (error) throw error;
      if (!row) return json({ error: 'That staff member was not found.' }, 404);
      const selfEdit = row.auth_uid === who.user.id;
      const patch: Record<string, unknown> = {};
      if (b.role !== undefined) {
        if (!ROLES.includes(b.role)) return json({ error: 'Unknown role.' }, 400);
        if (selfEdit && b.role !== 'Super Admin') return json({ error: 'You cannot take Super Admin away from yourself. Ask another Super Admin.' }, 400);
        patch.role = b.role;
      }
      if (b.active !== undefined) {
        if (selfEdit && !b.active) return json({ error: 'You cannot turn off your own access.' }, 400);
        patch.active = !!b.active;
      }
      if (b.name !== undefined && String(b.name).trim()) patch.data = { ...(row.data || {}), name: String(b.name).trim() };
      if (Object.keys(patch).length) { const { error: e3 } = await admin.from('staff').update(patch).eq('id', row.id); if (e3) throw e3; }
      if (b.password !== undefined) {
        if (String(b.password).length < 8) return json({ error: 'The password needs at least 8 characters.' }, 400);
        const { error: e4 } = await admin.auth.admin.updateUserById(row.auth_uid, { password: String(b.password) });
        if (e4) throw e4;
      }
      return json({ ok: true });                                                     // turned off: the database stops treating them as staff straight away (is_staff checks 'active')
    }

    return json({ error: 'Unknown action.' }, 400);
  } catch (e) {
    return json({ error: (e as Error)?.message || String(e) }, 500);
  }
});
