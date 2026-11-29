"""Shared config matrix for Aroha Shader encyclopedia."""
A = "Anime4K/Anime4K_"
BASE = ["--scale=ewa_lanczos", "--cscale=ewa_lanczos", "--dscale=mitchell", "--scale-antiring=0.8",
        "--cscale-antiring=0.8", "--sigmoid-upscaling=yes", "--correct-downscaling=yes", "--deband=no",
        "--dither-depth=auto"]
def S(*n): return list(n)
CONFIGS = {
  # id: (group, label, extra_opts, shaders)
  "bilinear":      ("scaler", "bilinear（最廉价参照）", ["--scale=bilinear","--cscale=bilinear","--sigmoid-upscaling=no"], []),
  "spline36":      ("scaler", "spline36", ["--scale=spline36","--cscale=spline36"], []),
  "mitchell":      ("scaler", "mitchell（偏柔）", ["--scale=mitchell","--cscale=mitchell"], []),
  "ewa_lanczos":   ("scaler", "ewa_lanczos（基线底座）", [], []),
  "ewa_lanczossharp": ("scaler", "ewa_lanczossharp", ["--scale=ewa_lanczossharp","--cscale=ewa_lanczossharp"], []),
  "ewa_sharp_ar0": ("antiring", "ewa_lanczossharp · antiring=0", ["--scale=ewa_lanczossharp","--cscale=ewa_lanczossharp","--scale-antiring=0","--cscale-antiring=0","--sigmoid-upscaling=no"], []),
  "ewa_sharp_ar08":("antiring", "ewa_lanczossharp · antiring=0.8", ["--scale=ewa_lanczossharp","--cscale=ewa_lanczossharp"], []),
  "krig":          ("chroma", "KrigBilateral 色度重建", [], S("CfL/KrigBilateral.glsl")),
  "ravu_zoom":     ("upscaler", "RAVU Zoom AR r3", [], S("RAISR/ravu_zoom_ar_r3.glsl")),
  "ravu_lite":     ("upscaler", "RAVU Lite AR r3", [], S("RAISR/ravu_lite_ar_r3.glsl")),
  "fsrcnnx16":     ("upscaler", "FSRCNNX x2 16-0-4-1", [], S("FSRCNNX/FSRCNNX_x2_16_0_4_1.glsl")),
  "fsrcnnx8_lineart": ("upscaler", "FSRCNNX x2 8 LineArt", [], S("FSRCNNX/FSRCNNX_x2_8_0_4_1_LineArt.glsl")),
  "artcnn_c4f16":  ("upscaler", "ArtCNN C4F16", [], S("ArtCNN/ArtCNN_C4F16.glsl")),
  "artcnn_c4f16_ds": ("upscaler", "ArtCNN C4F16_DS（去模糊锐化）", [], S("ArtCNN/ArtCNN_C4F16_DS.glsl")),
  "artcnn_c4f16_dn": ("upscaler", "ArtCNN C4F16_DN（降噪）", [], S("ArtCNN/ArtCNN_C4F16_DN.glsl")),
  "artcnn_c4f32":  ("upscaler", "ArtCNN C4F32", [], S("ArtCNN/ArtCNN_C4F32.glsl")),
  "a4k_up_m":      ("upscaler", "Anime4K Upscale CNN x2 M", [], S(A+"Upscale_CNN_x2_M.glsl")),
  "a4k_up_l":      ("upscaler", "Anime4K Upscale CNN x2 L", [], S(A+"Upscale_CNN_x2_L.glsl")),
  "a4k_up_ul":     ("upscaler", "Anime4K Upscale CNN x2 UL", [], S(A+"Upscale_CNN_x2_UL.glsl")),
  "a4k_rs_s":      ("restore", "Anime4K Restore CNN S", [], S(A+"Restore_CNN_S.glsl")),
  "a4k_rs_m":      ("restore", "Anime4K Restore CNN M", [], S(A+"Restore_CNN_M.glsl")),
  "a4k_rs_l":      ("restore", "Anime4K Restore CNN L", [], S(A+"Restore_CNN_L.glsl")),
  "a4k_rs_vl":     ("restore", "Anime4K Restore CNN VL", [], S(A+"Restore_CNN_VL.glsl")),
  "a4k_rs_ul":     ("restore", "Anime4K Restore CNN UL", [], S(A+"Restore_CNN_UL.glsl")),
  "a4k_rs_soft_m": ("restore", "Anime4K Restore CNN Soft M", [], S(A+"Restore_CNN_Soft_M.glsl")),
  "a4k_rs_soft_l": ("restore", "Anime4K Restore CNN Soft L", [], S(A+"Restore_CNN_Soft_L.glsl")),
  "a4k_rs_gan_ul": ("restore", "Anime4K Restore GAN UL", [], S(A+"Restore_GAN_UL.glsl")),
  "chain_m5":      ("chain", "M5 基线：Clamp + Restore M + Upscale M", [], S(A+"Clamp_Highlights.glsl", A+"Restore_CNN_M.glsl", A+"Upscale_CNN_x2_M.glsl")),
  "chain_m5_rl":   ("chain", "候选：Clamp + Restore L + Upscale M", [], S(A+"Clamp_Highlights.glsl", A+"Restore_CNN_L.glsl", A+"Upscale_CNN_x2_M.glsl")),
  "chain_m5_softl":("chain", "候选：Clamp + Restore Soft L + Upscale M", [], S(A+"Clamp_Highlights.glsl", A+"Restore_CNN_Soft_L.glsl", A+"Upscale_CNN_x2_M.glsl")),
  "chain_artcnn":  ("chain", "候选：Krig + ArtCNN C4F16_DS", [], S("CfL/KrigBilateral.glsl", "ArtCNN/ArtCNN_C4F16_DS.glsl")),
  "chain_tigerest_default": ("chain", "Tigerest 默认：SSimDS + Krig + RAVU Zoom", ["--deband=no"], S("SSim/SSimDownscaler_RT.glsl","CfL/KrigBilateral.glsl","RAISR/ravu_zoom_ar_r3.glsl")),
  "chain_aggressive": ("chain", "激进：Restore UL + Upscale UL + Thin HQ", [], S(A+"Restore_CNN_UL.glsl", A+"Upscale_CNN_x2_UL.glsl", A+"Thin_HQ.glsl")),
  "deband_off":    ("deband", "Deband 关", [], []),
  "deband_m5":     ("deband", "Deband 轻（1/24/12/6，M5 基线）", ["--deband=yes","--deband-iterations=1","--deband-threshold=24","--deband-range=12","--deband-grain=6"], []),
  "deband_default":("deband", "Deband 中（3/24/12/12，Tigerest 默认）", ["--deband=yes","--deband-iterations=3","--deband-threshold=24","--deband-range=12","--deband-grain=12"], []),
  "deband_strong": ("deband", "Deband 强（4/48/18/6）", ["--deband=yes","--deband-iterations=4","--deband-threshold=48","--deband-range=18","--deband-grain=6"], []),
}
# test frames: (clip, seconds, crop x,y,w,h on 2940x1654 output, note)
FRAMES = {
  # id: (clip, seconds, crop (x,y,w,h) on 2940x1654 output, note)
  "himmel":   ("frieren", 21.0, (1150,360,480,300), "芙莉莲 PV · 窗边人物：逆光渐变 + 面部细线（0.42 Mbps 重压缩源）"),
  "walk":     ("frieren", 45.0, (1290,300,480,300), "芙莉莲 PV · 石墙小路：背景纹理与人物线稿"),
  "sky":      ("frieren", 9.0,  (1700,900,480,300), "芙莉莲 PV · 星空：暗部大面积渐变（色带重灾区）"),
  "band":     ("bocchi", 36.0,  (560,440,480,300),  "孤独摇滚 BD OP · 四人群像：细小五官线条"),
  "eye":      ("bocchi", 84.0,  (1400,560,480,300), "孤独摇滚 BD OP · 眼部特写：睫毛与高光"),
  "ryo":      ("bocchi", 57.0,  (760,560,480,300), "孤独摇滚 BD OP · 山田凉 + 铁网背景：线稿与高频纹理"),
  "bebop":    ("bebop", 27.0,   (520,676,480,300),  "星际牛仔 1998 OP · 平涂墨线（老片 4:3 / 30p）"),
}

# BD (Emby) frames — clip paths are relative to aroha-lab/bench; crops filled after full renders
BD = "../footage-bd/"
FRAMES_BD = {
  "bd_bocchi_eye":  (BD+"bocchi_e1.mkv", 21.0, (1000,470,480,300), "孤独摇滚 BD · 眼部特写（1080p Remux 31 Mbps）"),
  "bd_bocchi_street": (BD+"bocchi_e1.mkv", 6.0, (900,500,480,300), "孤独摇滚 BD · 街头：人物与背景细节"),
  "bd_violet":      (BD+"violet.mkv", 27.0, (1640,300,480,300), "紫罗兰永恒花园 BD · 人物特写（京阿尼高细节）"),
  "bd_5cm_night":   (BD+"5cm_a.mkv", 12.0, (780,180,480,300), "秒速五厘米 BD · 雪夜屋顶：暗部渐变"),
  "bd_5cm_class":   (BD+"5cm_b.mkv", 0.0, (1000,540,480,300), "秒速五厘米 BD · 教室：细线与逆光"),
  "bd_bebop_gate":  (BD+"bebop.mkv", 6.0, (1130,320,480,300), "星际牛仔 BD · 收费站屏幕：赛璐璐线稿与文字（1448×1080 4:3）"),
  "bd_bebop_man":   (BD+"bebop.mkv", 18.0, (800,800,480,300), "星际牛仔 BD · 人物：老片线条与颗粒"),
  "bd_frieren_4k":  (BD+"frieren_a.mkv", 9.0, (1180,330,480,300), "芙莉莲 4K HEVC 10bit · 海塔特写：4K 源缩小到屏幕"),
}

