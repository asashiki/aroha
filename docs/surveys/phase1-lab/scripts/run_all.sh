cd ~/Project/Aroha/aroha-lab/off
B=../footage-bd
nice python3 off_bench.py $B/bocchi_op.mkv 10 240 bilinear,spline36,mitchell,ewa_lanczos,ewa_lanczossharp,ewa_sharp_ar0,ewa_sharp_ar08,krig,ravu_zoom,ravu_lite,fsrcnnx16,fsrcnnx8_lineart,a4k_up_m,a4k_up_l,a4k_up_ul,a4k_rs_s,a4k_rs_m,a4k_rs_l,a4k_rs_vl,a4k_rs_ul,a4k_rs_soft_m,a4k_rs_soft_l,a4k_rs_gan_ul,chain_m5,chain_m5_rl,chain_m5_softl,chain_tigerest_default,chain_aggressive,deband_off,deband_m5,deband_default,deband_strong
nice python3 off_bench.py $B/frieren_a.mkv 5 240 bilinear,ewa_lanczos,a4k_rs_m,a4k_rs_l,chain_m5,chain_m5_rl,chain_tigerest_default,krig
nice python3 off_bench.py $B/bebop.mkv 5 240 bilinear,ewa_lanczos,chain_m5,chain_m5_rl,chain_m5_softl,chain_tigerest_default
for s in 1920x1080 2560x1440 3456x1944 3840x2160; do nice python3 off_bench.py $B/bocchi_op.mkv 10 240 ewa_lanczos,chain_m5,chain_m5_rl,a4k_rs_vl,chain_tigerest_default $s; done
echo ALLDONE
