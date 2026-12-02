import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const RESEND_API_KEY = Deno.env.get("RESEND_API_KEY");
const NOTIFY_MAILBOX = Deno.env.get("NOTIFY_MAILBOX");

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

// Hàm build Adaptive Card JSON cho Teams
// v5.6: dòng tiêu đề có thêm "<TGĐ/PTGĐ…> đã ký" (thẻ từ chối: "… từ chối") canh phải;
//       "Ghi chú" luôn hiện (ghi "—" khi trống), cả thẻ hoàn thành lẫn từ chối.
function buildAdaptiveCard(
  ten_ho_so: string,
  nguoi_nhan: string,
  phong_ban?: string,
  ngay_gui?: string,
  ghichu?: string,
  trang_thai?: string,
  ly_do_tu_choi?: string,
  trinh_den_ngan?: string
) {
  const isRejected = trang_thai === "rejected";

  const facts = [
    { title: "📑 Tên hồ sơ", value: ten_ho_so },
    { title: "👤 Người gửi", value: nguoi_nhan },
    { title: "🏬 Phòng ban", value: phong_ban || "—" },
    { title: "🗓️ Ngày gửi", value: ngay_gui || "—" },
  ];

  if (isRejected && ly_do_tu_choi) {
    facts.push({ title: "❌ Lý do từ chối", value: ly_do_tu_choi });
  }

  facts.push({ title: "📝 Ghi chú", value: ghichu || "—" });

  return {
    type: "AdaptiveCard",
    $schema: "http://adaptivecards.io/schemas/adaptive-card.json",
    version: "1.5",
    body: [
      {
        type: "Container",
        style: isRejected ? "attention" : "good",
        bleed: true,
        items: [
          // Dòng tiêu đề: trái "✅ Hồ sơ hoàn thành", phải "PTGĐ KD đã ký" (cùng một dòng)
          {
            type: "ColumnSet",
            columns: [
              {
                type: "Column",
                width: "stretch",
                verticalContentAlignment: "Center",
                items: [
                  {
                    type: "TextBlock",
                    text: isRejected ? "❌ Hồ sơ bị từ chối" : "✅ Hồ sơ hoàn thành",
                    weight: "Bolder",
                    size: "Medium",
                    wrap: true,
                  },
                ],
              },
              {
                type: "Column",
                width: "auto",
                verticalContentAlignment: "Center",
                items: [
                  {
                    type: "TextBlock",
                    text: trinh_den_ngan ? `${trinh_den_ngan} ${isRejected ? "từ chối" : "đã ký"}` : "",
                    weight: "Bolder",
                    color: isRejected ? "Attention" : "Good",
                    horizontalAlignment: "Right",
                    wrap: true,
                  },
                ],
              },
            ],
          },
          {
            type: "FactSet",
            facts,
          },
        ],
      },
    ],
  };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const { email, ten_ho_so, nguoi_nhan, phong_ban, ngay_gui, ghichu, trang_thai, ly_do_tu_choi, trinh_den_ngan } = await req.json();
    if (!email || !ten_ho_so) {
      return new Response(
        JSON.stringify({ error: "Thiếu email hoặc tên hồ sơ" }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    const card = buildAdaptiveCard(ten_ho_so, nguoi_nhan, phong_ban, ngay_gui, ghichu, trang_thai, ly_do_tu_choi, trinh_den_ngan);

    const resendResponse = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${RESEND_API_KEY}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        from: "onboarding@resend.dev",
        to: [NOTIFY_MAILBOX],
        subject: "[TRINHKY-NOTIFY]",
        text: JSON.stringify({
          to: email,
          card: JSON.stringify(card),
        }),
      }),
    });

    const result = await resendResponse.json();

    if (!resendResponse.ok) {
      console.error("Lỗi gửi email:", result);
      return new Response(JSON.stringify({ error: result }), {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    return new Response(JSON.stringify({ success: true, result }), {
      status: 200,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  } catch (err) {
    console.error(err);
    return new Response(JSON.stringify({ error: String(err) }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});
