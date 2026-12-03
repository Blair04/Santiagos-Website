// Supabase Edge Function: ai-recommendations
//
// POST { "action": "restock" }  -> restock suggestions calculated from the store's own order history
// POST { "action": "trending" } -> popular furniture in Philippine online stores (SerpAPI Google Shopping)
//
// Secret (Supabase dashboard -> Edge Functions -> Secrets):
//   SERPAPI_API_KEY - used for "trending"
// SUPABASE_URL and the public API key are provided by Supabase automatically.
//
// Only signed-in, active managers can call this function, so nobody else can use up the SerpAPI searches.

import { createClient, type SupabaseClient } from "jsr:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-region",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const DAY_MS = 24 * 60 * 60 * 1000;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

class HttpError extends Error {
  constructor(public status: number, message: string) {
    super(message);
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Use POST." }, 405);

  try {
    const authHeader = req.headers.get("Authorization") ?? "";
    const supabase = createClient(Deno.env.get("SUPABASE_URL")!, publicApiKey(), {
      global: { headers: { Authorization: authHeader } },
    });
    await requireActiveManager(supabase, authHeader);

    const body = await req.json().catch(() => ({}));
    const action = (body as { action?: string }).action;

    if (action === "restock") return json(await buildRestockRecommendations(supabase));
    if (action === "trending") return json(await fetchTrendingFurniture(supabase));
    return json({ error: 'Unknown action. Use "restock" or "trending".' }, 400);
  } catch (error) {
    if (error instanceof HttpError) return json({ error: error.message }, error.status);
    console.error(error);
    return json({ error: "Something went wrong while generating recommendations." }, 500);
  }
});

// The legacy anon key if present, otherwise the newer default publishable key.
// Both only have public (Row Level Security) access; the user's own session decides what it can read.
function publicApiKey(): string {
  const legacy = Deno.env.get("SUPABASE_ANON_KEY");
  if (legacy) return legacy;
  const publishable = JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") ?? "{}");
  return publishable["default"];
}

async function requireActiveManager(supabase: SupabaseClient, authHeader: string) {
  const token = authHeader.replace(/^Bearer\s+/i, "");
  const { data: userData, error: userError } = await supabase.auth.getUser(token);
  if (userError || !userData?.user) throw new HttpError(401, "Please sign in again.");

  const { data: manager, error } = await supabase
    .from("managers")
    .select("id, is_active")
    .eq("id", userData.user.id)
    .maybeSingle();
  if (error) throw new HttpError(500, "Could not verify your manager account.");
  if (!manager || manager.is_active === false) {
    throw new HttpError(403, "Only active managers can use recommendations.");
  }
}

// ---------------------------------------------------------------------------
// Restock suggestions (pure calculation, no AI service)
// ---------------------------------------------------------------------------

// Restock so there is enough for this many days of demand at the current pace...
const COVER_DAYS = 30;
// ...plus this many days as a safety buffer.
const BUFFER_DAYS = 7;
// Days of stock left at or below which an item gets each priority.
const HIGH_PRIORITY_DAYS = 14;
const MEDIUM_PRIORITY_DAYS = 30;
const LOW_PRIORITY_DAYS = 45;
// Top share of selling variants (by weekly pace) that count as "fast sellers".
const FAST_SELLER_SHARE = 0.25;

type Priority = "high" | "medium" | "low";

type Sale = { variantId: number; qty: number; at: number };

async function buildRestockRecommendations(supabase: SupabaseClient) {
  const [variantsRes, furnitureRes, categoriesRes, preordersRes, itemsRes] = await Promise.all([
    supabase.from("VARIANT").select("variant_id, furniture_id, color, stock, is_archived"),
    supabase.from("FURNITURE").select("furniture_id, furniture_name, category_id, is_archived"),
    supabase.from("CATEGORY").select("category_id, category_name"),
    supabase.from("PREORDER").select("preorder_id, status, preordered_at"),
    supabase.from("PREORDER_ITEMS").select("preorder_id, variant_id, quantity, created_at"),
  ]);
  for (const res of [variantsRes, furnitureRes, categoriesRes, preordersRes, itemsRes]) {
    if (res.error) throw new HttpError(500, "Could not load store records.");
  }

  const furnitureById = new Map(furnitureRes.data!.map((f) => [f.furniture_id, f]));
  const categoryById = new Map(categoriesRes.data!.map((c) => [c.category_id, c.category_name]));
  const preorderById = new Map(preordersRes.data!.map((p) => [p.preorder_id, p]));

  const now = Date.now();

  // Every non-cancelled order slip line counts as demand.
  const sales: Sale[] = [];
  for (const item of itemsRes.data!) {
    const preorder = preorderById.get(item.preorder_id);
    const status = String(preorder?.status ?? "").toLowerCase();
    if (status === "cancelled" || status === "canceled") continue;
    const at = Date.parse(preorder?.preordered_at ?? item.created_at);
    if (Number.isNaN(at) || item.variant_id == null) continue;
    sales.push({ variantId: item.variant_id, qty: Number(item.quantity ?? 0), at });
  }

  const firstSaleAt = sales.length ? Math.min(...sales.map((s) => s.at)) : now;
  const historyDays = Math.max(1, Math.round((now - firstSaleAt) / DAY_MS));
  const recentWindowDays = Math.min(30, historyDays);
  const sum = (list: Sale[]) => list.reduce((total, s) => total + s.qty, 0);

  const variants = [];
  for (const variant of variantsRes.data!) {
    const furniture = furnitureById.get(variant.furniture_id);
    if (variant.is_archived || !furniture || furniture.is_archived) continue;

    const own = sales.filter((s) => s.variantId === variant.variant_id);
    const last30 = sum(own.filter((s) => now - s.at <= 30 * DAY_MS));
    const last90 = sum(own.filter((s) => now - s.at <= 90 * DAY_MS));
    const allTime = sum(own);
    const lastSale = own.length ? Math.max(...own.map((s) => s.at)) : null;

    // Use the last 30 days' pace; if nothing sold recently, fall back to the whole history.
    const recentDailyRate = last30 / recentWindowDays;
    const dailyRate = recentDailyRate > 0 ? recentDailyRate : allTime / historyDays;
    const stock = Math.max(0, Number(variant.stock ?? 0));

    variants.push({
      variant_id: variant.variant_id as number,
      furniture_name: furniture.furniture_name as string,
      color: (variant.color ?? "") as string,
      category: (categoryById.get(furniture.category_id) ?? "Uncategorized") as string,
      current_stock: stock,
      units_sold_last_30_days: last30,
      units_sold_last_90_days: last90,
      units_sold_all_time: allTime,
      average_units_per_week: Math.round(dailyRate * 7 * 10) / 10,
      estimated_days_of_stock_left: dailyRate > 0 ? Math.floor(stock / dailyRate) : null,
      last_sold_on: lastSale ? new Date(lastSale).toISOString().slice(0, 10) : null,
      dailyRate,
    });
  }

  // Fast sellers: the top quarter of variants that have sold, by pace.
  const selling = variants.filter((v) => v.dailyRate > 0).sort((a, b) => b.dailyRate - a.dailyRate);
  const fastSellerCount = Math.max(1, Math.ceil(selling.length * FAST_SELLER_SHARE));
  const fastSellerIds = new Set(selling.slice(0, fastSellerCount).map((v) => v.variant_id));

  const recommendations = [];
  for (const v of variants) {
    if (v.dailyRate <= 0) continue; // never sold: no demand to restock for

    const daysLeft = v.estimated_days_of_stock_left ?? 0;
    let priority: Priority | null = null;
    if (v.current_stock === 0) {
      // Out of stock: urgent if it sold recently, otherwise it is a slow mover.
      priority = v.units_sold_last_30_days > 0 ? "high" : "medium";
    } else if (daysLeft <= HIGH_PRIORITY_DAYS) priority = "high";
    else if (daysLeft <= MEDIUM_PRIORITY_DAYS) priority = "medium";
    else if (daysLeft <= LOW_PRIORITY_DAYS) priority = "low";
    if (!priority) continue;

    const target = Math.ceil(v.dailyRate * (COVER_DAYS + BUFFER_DAYS));
    const qty = Math.max(1, target - v.current_stock);
    const isFastSeller = fastSellerIds.has(v.variant_id);

    let reason: string;
    if (v.current_stock === 0 && v.units_sold_last_30_days > 0) {
      reason = `Out of stock. Sold ${v.units_sold_last_30_days} in the last 30 days.`;
    } else if (v.current_stock === 0) {
      reason =
        `Out of stock, but a slow seller: ${v.units_sold_all_time} sold in the last ${historyDays} days` +
        (v.last_sold_on ? `, last on ${v.last_sold_on}.` : ".");
    } else if (v.units_sold_last_30_days > 0) {
      reason =
        `Sold ${v.units_sold_last_30_days} in the last 30 days and ${v.current_stock} left, ` +
        `about ${daysLeft} days of stock.`;
    } else {
      reason =
        `Sold ${v.units_sold_all_time} in the last ${historyDays} days and ${v.current_stock} left, ` +
        `about ${daysLeft} days of stock.`;
    }
    if (isFastSeller) reason += " One of your fastest sellers.";

    const { dailyRate: _rate, ...publicFields } = v;
    recommendations.push({
      ...publicFields,
      priority,
      suggested_restock_qty: qty,
      reason,
      is_fast_seller: isFastSeller,
    });
  }

  // Most urgent first: priority, then fastest sellers, then fewest days left.
  const rank: Record<Priority, number> = { high: 0, medium: 1, low: 2 };
  recommendations.sort(
    (a, b) =>
      rank[a.priority] - rank[b.priority] ||
      b.average_units_per_week - a.average_units_per_week ||
      (a.estimated_days_of_stock_left ?? 0) - (b.estimated_days_of_stock_left ?? 0),
  );

  return {
    summary: buildSummary(recommendations, selling[0], historyDays),
    recommendations,
    generated_at: new Date(now).toISOString(),
  };
}

function buildSummary(
  recommendations: { priority: Priority }[],
  fastest: { furniture_name: string; color: string; average_units_per_week: number } | undefined,
  historyDays: number,
): string {
  if (!fastest) return "There are no sales in your order slips yet, so there is nothing to base restocking on.";

  const fastestName = fastest.color ? `${fastest.furniture_name} – ${fastest.color}` : fastest.furniture_name;
  const fastestText = `Your fastest seller is ${fastestName} at about ${fastest.average_units_per_week} per week.`;

  if (recommendations.length === 0) {
    return `Everything has enough stock for at least the next ${LOW_PRIORITY_DAYS} days at its current pace. ${fastestText}`;
  }

  const count = (p: Priority) => recommendations.filter((r) => r.priority === p).length;
  const parts = [
    count("high") && `${count("high")} high`,
    count("medium") && `${count("medium")} medium`,
    count("low") && `${count("low")} low`,
  ].filter(Boolean);
  const noun = recommendations.length === 1 ? "product needs" : "products need";
  return (
    `${recommendations.length} ${noun} restocking (${parts.join(", ")} priority), ` +
    `based on ${historyDays} days of order slips. ${fastestText}`
  );
}

// ---------------------------------------------------------------------------
// Bestselling furniture online
// ---------------------------------------------------------------------------

const FALLBACK_CATEGORIES = ["Sofa", "Bed", "Dining Table", "Chair", "Cabinet"];
const MAX_CATEGORIES = 8;
const PRODUCTS_PER_CATEGORY = 4;

type ShoppingResult = {
  title?: string;
  source?: string;
  price?: string;
  rating?: number;
  reviews?: number;
  thumbnail?: string;
  serpapi_thumbnail?: string;
  product_link?: string;
};

async function fetchTrendingFurniture(supabase: SupabaseClient) {
  const apiKey = Deno.env.get("SERPAPI_API_KEY");
  if (!apiKey) throw new HttpError(500, "The SERPAPI_API_KEY secret is not set in Supabase.");

  const { data: categoryRows, error } = await supabase
    .from("CATEGORY")
    .select("category_name")
    .order("category_name");
  if (error) throw new HttpError(500, "Could not load categories.");

  const names = (categoryRows ?? [])
    .map((c) => String(c.category_name ?? "").trim())
    .filter((name) => name.length > 0);
  const categories = (names.length ? names : FALLBACK_CATEGORIES).slice(0, MAX_CATEGORIES);

  const results = await Promise.all(
    categories.map(async (category) => {
      const params = new URLSearchParams({
        engine: "google_shopping",
        q: `${category} furniture`,
        gl: "ph",
        hl: "en",
        google_domain: "google.com.ph",
        api_key: apiKey,
      });
      try {
        const res = await fetch(`https://serpapi.com/search.json?${params}`);
        const data = await res.json();
        if (!res.ok || data.error) {
          console.error("SerpAPI error", category, res.status, data.error);
          return { category, products: [], error: "Could not load results for this category." };
        }
        const products = ((data.shopping_results ?? []) as ShoppingResult[])
          .filter((p) => p.title && (p.serpapi_thumbnail || p.thumbnail))
          // Google Shopping has no sales rank, so the number of reviews stands in for popularity.
          .sort((a, b) => (b.reviews ?? 0) - (a.reviews ?? 0) || (b.rating ?? 0) - (a.rating ?? 0))
          .slice(0, PRODUCTS_PER_CATEGORY)
          .map((p) => ({
            title: p.title,
            store: p.source ?? "Unknown store",
            price: p.price ?? null,
            rating: p.rating ?? null,
            reviews: p.reviews ?? null,
            image: p.serpapi_thumbnail ?? p.thumbnail,
            link: p.product_link ?? null,
          }));
        return { category, products };
      } catch (err) {
        console.error("SerpAPI request failed", category, err);
        return { category, products: [], error: "Could not load results for this category." };
      }
    }),
  );

  return { categories: results, generated_at: new Date().toISOString() };
}
