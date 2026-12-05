// =====================================================================
//  Adaptador Supabase — substitueix el mode local (localStorage).
//  1) Omple SUPABASE_URL i SUPABASE_ANON_KEY (Supabase > Project Settings > API)
//  2) A index.html, descomenta les dues <script> que carreguen supabase-js i aquest fitxer.
//  La clau "anon" és pública per disseny: la seguretat la donen RLS + les funcions RPC.
// =====================================================================
const SUPABASE_URL = 'https://irvvzfnlhimmvoojnmgs.supabase.co';
const SUPABASE_ANON_KEY = 'sb_publishable_L5zs_GmRMZpgC9SQAfG7IA_jKOCaVHE';

(() => {
  // Si encara no hi ha claus (o supabase-js no s'ha carregat), l'app es queda en mode prova local
  if (SUPABASE_URL.includes('EL-TEU-PROJECTE') || typeof supabase === 'undefined') {
    console.warn('Supabase no configurat: mode prova local');
    return;
  }
  const sb =supabase.createClient(SUPABASE_URL, SUPABASE_ANON_KEY);
  async function rpc(fn, args) {
    const { data, error } = await sb.rpc(fn, args);
    if (error) throw new Error(error.message);
    if (data && data.error) throw new Error(data.error);
    return data;
  }
  window.API = {
    mode: 'supabase',
    loginPin: pin => rpc('login_pin', { p_pin: String(pin) }),
    me: token => rpc('player_me', { p_token: token }),
    kill: (token, code) => rpc('player_kill', { p_token: token, p_code: code }),
    selfDeath: token => rpc('player_self_death', { p_token: token }),
    stats: () => rpc('public_stats'),
    admin: {
      login: pw => rpc('admin_state', { pw }).then(() => true),
      state: pw => rpc('admin_state', { pw }),
      addPlayers: (pw, list) => rpc('admin_add_players', { pw, p_list: list }),
      deletePlayer: (pw, id) => rpc('admin_delete_player', { pw, p_id: id }),
      start: pw => rpc('admin_start', { pw }),
      reset: pw => rpc('admin_reset', { pw }),
      wipe: pw => rpc('admin_wipe', { pw }),
      withdraw: (pw, id) => rpc('admin_withdraw', { pw, p_id: id }),
      revert: (pw, eventId) => rpc('admin_revert', { pw, p_event: eventId }),
      setPassword: (pw, p_new) => rpc('admin_set_password', { pw, p_new }),
    },
    // Temps real: qualsevol canvi a "events" (mort, sorteig, revertir...) refresca la pantalla
    subscribe(cb) {
      sb.channel('pastanaga-events')
        .on('postgres_changes', { event: '*', schema: 'public', table: 'events' }, () => cb())
        .subscribe();
    },
  };
})();
