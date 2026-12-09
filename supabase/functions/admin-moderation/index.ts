import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { handleCors } from '../_shared/cors.ts';
import { getSupabaseClient, getSupabaseAdmin } from '../_shared/supabase.ts';
import { requireAuth, jsonResponse, errorResponse } from '../_shared/validation.ts';
import { requireAdmin } from '../_shared/admin.ts';

// Moderation queue for the admin console (#271, Apple 1.2 "method for
// review"). Two actions:
//   { action: 'list', status?: 'open'|'reviewed'|'actioned'|'dismissed' }
//     → reports newest-first with reporter/target usernames, plus each
//       target's open-report count so repeat offenders stand out.
//   { action: 'update_status', report_id, status }
//     → human verdict on one report. Reports never auto-punish — this is
//       the review trail, and any sanction is a separate manual act.
serve(async (req) => {
  const corsResponse = handleCors(req);
  if (corsResponse) return corsResponse;

  try {
    const supabase = getSupabaseClient(req);
    const admin = getSupabaseAdmin();
    const auth = await requireAuth(supabase);
    if (auth.error) return auth.error;

    const denied = await requireAdmin(admin, auth.user.id);
    if (denied) return denied;

    const body = await req.json() as Record<string, unknown>;
    const action = body.action;

    if (action === 'list') {
      const status = body.status;
      let query = admin
        .from('user_reports')
        .select(
          'id, reporter_id, target_id, context, context_id, reason, detail, status, created_at,' +
          ' reporter:profiles!user_reports_reporter_id_fkey(username),' +
          ' target:profiles!user_reports_target_id_fkey(username)',
        )
        .order('created_at', { ascending: false })
        .limit(200);
      if (typeof status === 'string' && status.length > 0) {
        query = query.eq('status', status);
      }
      const { data, error } = await query;
      if (error) {
        console.error('moderation list failed:', error);
        return errorResponse('Could not load reports', 500);
      }

      // Open-report count per target: repeat offenders float to the top of
      // the admin's attention without any client-side joins.
      const { data: counts } = await admin
        .from('user_reports')
        .select('target_id')
        .eq('status', 'open');
      const openByTarget: Record<string, number> = {};
      for (const row of counts ?? []) {
        openByTarget[row.target_id] = (openByTarget[row.target_id] ?? 0) + 1;
      }

      return jsonResponse({
        ok: true,
        reports: (data ?? []).map((r) => ({
          ...r,
          target_open_reports: openByTarget[r.target_id] ?? 0,
        })),
      });
    }

    if (action === 'update_status') {
      const reportId = body.report_id;
      const status = body.status;
      const allowed = ['open', 'reviewed', 'actioned', 'dismissed'];
      if (typeof reportId !== 'string' || !allowed.includes(status as string)) {
        return errorResponse('report_id and a valid status are required', 400, 'BAD_VALUE');
      }
      const { error } = await admin
        .from('user_reports')
        .update({ status })
        .eq('id', reportId);
      if (error) {
        console.error('moderation update failed:', error);
        return errorResponse('Could not update the report', 500);
      }
      return jsonResponse({ ok: true });
    }

    return errorResponse('Unknown action', 400, 'BAD_ACTION');
  } catch (error) {
    console.error('admin-moderation error:', error);
    return errorResponse('Internal server error', 500);
  }
});
