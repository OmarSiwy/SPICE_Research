# What follows a voltage: the forms, counted

Written by `forms.py` on 24 December 2026; the decks are those the reader refused then, the devices the kits' own. A form is the least an engine needs.

## gf180mcuD, the devices refused

29 of 29 have one; 29 elements, 15 different expressions

| form | decks or devices | different | shortest example |
|---|---|---|---|
| pieces: ?:, comparisons, min, max, abs | 21 | 11 | `rb 1 2 r='r_temp*r_n*(r_rsh0+r_vc1*abs(v(1,2))/r_n+r_vc2*abs(v(1,2))*abs(v(1,2))/r_n/r_n)'` (rm1) |
| smooth: quotients, exp, sqrt, tanh | 8 | 4 | `c_moscap 1 2 c='cap_nmos_03v3_corner*c_length*c_width*(cvar1+cvar2*tanh(cvar3*v(1,2)+cvar4))' dtemp=dtemp` (cap_nmos_03v3) |

| element | decks or devices | different | shortest example |
|---|---|---|---|
| R | 21 | 11 | `rb 1 2 r='r_temp*r_n*(r_rsh0+r_vc1*abs(v(1,2))/r_n+r_vc2*abs(v(1,2))*abs(v(1,2))/r_n/r_n)'` (rm1) |
| C | 8 | 4 | `c_moscap 1 2 c='cap_nmos_03v3_corner*c_length*c_width*(cvar1+cvar2*tanh(cvar3*v(1,2)+cvar4))' dtemp=dtemp` (cap_nmos_03v3) |

| uses | decks or devices | different | shortest example |
|---|---|---|---|
| 1 control | 29 | 15 | `rb 1 2 r='r_temp*r_n*(r_rsh0+r_vc1*abs(v(1,2))/r_n+r_vc2*abs(v(1,2))*abs(v(1,2))/r_n/r_n)'` (rm1) |
| its own two nodes alone | 27 | 13 | `rb 1 2 r='r_temp*r_n*(r_rsh0+r_vc1*abs(v(1,2))/r_n+r_vc2*abs(v(1,2))*abs(v(1,2))/r_n/r_n)'` (rm1) |
| min, max, abs, limit, u | 21 | 11 | `rb 1 2 r='r_temp*r_n*(r_rsh0+r_vc1*abs(v(1,2))/r_n+r_vc2*abs(v(1,2))*abs(v(1,2))/r_n/r_n)'` (rm1) |
| exp, sqrt, pow, tanh ... | 10 | 6 | `c_moscap 1 2 c='cap_nmos_03v3_corner*c_length*c_width*(cvar1+cvar2*tanh(cvar3*v(1,2)+cvar4))' dtemp=dtemp` (cap_nmos_03v3) |
| temperature | 2 | 2 | `rd2 d2 d1 'max(0.1, (rd*pfet_10v0_asym_drdsw*(1+trd1*(temper+dtemp-25))/(w/nf-wb)*(tanh(ra*(v(s,d)-rb*(l-lb)/( ...` (pfet_10v0_asym) |
| other nodes | 2 | 2 | `rd2 d2 d1 'max(0.1, (rd*pfet_10v0_asym_drdsw*(1+trd1*(temper+dtemp-25))/(w/nf-wb)*(tanh(ra*(v(s,d)-rb*(l-lb)/( ...` (pfet_10v0_asym) |

| served once the engine has, in this order | more | altogether |
|---|---|---|
| smooth: quotients, exp, sqrt, tanh | 8 | 8 |
| pieces: ?:, comparisons, min, max, abs | 21 | 29 |

## sky130A, the devices refused

14 of 14 have one; 16 elements, 8 different expressions

| form | decks or devices | different | shortest example |
|---|---|---|---|
| pieces: ?:, comparisons, min, max, abs | 14 | 7 | `rldd d d1 r='abs((1/w)*(rdrift/(1+vgdep*(v(g,s)-vth-vbdep*v(b,s))))*(1+pwr((abs(v(d,s)+vth2-min(v(d1,s),60))/( ...` (sky130_fd_pr__nfet_20v0) |
| smooth: quotients, exp, sqrt, tanh | 1 | 1 | `cg c0 p2 q='cmin*vm*(v(c0)-v(p2))+((0.5*(cmax+cmin)-cmin)*(v(c0)-v(p2))+0.5*(cmax-cmin)*(1/1.9)*(cnwvc_slope1* ...` (sky130_fd_pr__cap_var_lvt) |

| element | decks or devices | different | shortest example |
|---|---|---|---|
| R | 14 | 6 | `rldd d d1 r='abs((1/w)*(rdrift/(1+vgdep*(v(g,s)-vth-vbdep*v(b,s))))*(1+pwr((abs(v(d,s)+vth2-min(v(d1,s),60))/( ...` (sky130_fd_pr__nfet_20v0) |
| C | 2 | 2 | `cg c0 p2 q='cmin*vm*(v(c0)-v(p2))+((0.5*(cmax+cmin)-cmin)*(v(c0)-v(p2))+0.5*(cmax-cmin)*(1/1.9)*(cnwvc_slope1* ...` (sky130_fd_pr__cap_var_lvt) |

| uses | decks or devices | different | shortest example |
|---|---|---|---|
| min, max, abs, limit, u | 14 | 7 | `rldd d d1 r='abs((1/w)*(rdrift/(1+vgdep*(v(g,s)-vth-vbdep*v(b,s))))*(1+pwr((abs(v(d,s)+vth2-min(v(d1,s),60))/( ...` (sky130_fd_pr__nfet_20v0) |
| other nodes | 14 | 6 | `rldd d d1 r='abs((1/w)*(rdrift/(1+vgdep*(v(g,s)-vth-vbdep*v(b,s))))*(1+pwr((abs(v(d,s)+vth2-min(v(d1,s),60))/( ...` (sky130_fd_pr__nfet_20v0) |
| exp, sqrt, pow, tanh ... | 13 | 7 | `rldd d d1 r='abs((1/w)*(rdrift/(1+vgdep*(v(g,s)-vth-vbdep*v(b,s))))*(1+pwr((abs(v(d,s)+vth2-min(v(d1,s),60))/( ...` (sky130_fd_pr__nfet_20v0) |
| 2 controls | 8 | 5 | `rbody t1 t2 resbody r = {rbody*(1-bp2+bp2*sqrt(1+(bq2*abs(v(t1,t2))*Efac)**2))* (sub1+sub2*tanh(sub3*(min(v(su ...` (sky130_fd_pr__res_xhigh_po) |
| a quotient of voltages | 5 | 2 | `rldd d d1 r='abs((1/w)*(rdrift/(1+vgdep*(v(g,s)-vth-vbdep*v(b,s))))*(1+pwr((abs(v(d,s)+vth2-min(v(d1,s),60))/( ...` (sky130_fd_pr__nfet_20v0) |
| 4 or more controls | 4 | 1 | `rldd d d1 r='abs((1/w)*(rdrift/(1+vgdep*(v(g,s)-vth-vbdep*v(b,s))))*(1+pwr((abs(v(d,s)+vth2-min(v(d1,s),60))/( ...` (sky130_fd_pr__nfet_20v0) |
| its own two nodes alone | 2 | 2 | `cg c0 p2 q='cmin*vm*(v(c0)-v(p2))+((0.5*(cmax+cmin)-cmin)*(v(c0)-v(p2))+0.5*(cmax-cmin)*(1/1.9)*(cnwvc_slope1* ...` (sky130_fd_pr__cap_var_lvt) |
| 3 controls | 2 | 2 | `rldd d d1 r='abs( (1/w)*(rdrift_sky130_fd_pr__pfet_20v0 /(1+0*(0-0-0 )) )* (1+0*pwr((abs(v(s,d)+vth2-min(v(s,d ...` (sky130_fd_pr__pfet_20v0) |
| temperature | 1 | 1 | `Rsky130_fd_pr__res_iso_pw r0 r1 r = {rtot*sw_pw_rs_mc*((l+dl)/w)*(1-av*(max(v(r0),v(r1))-min(v(r0),v(r1))))*(1 ...` (sky130_fd_pr__res_iso_pw) |

| served once the engine has, in this order | more | altogether |
|---|---|---|
| pieces: ?:, comparisons, min, max, abs | 14 | 14 |
## the refused decks

67 of 548 have one; 136 elements, 83 different expressions

| form | decks or devices | different | shortest example |
|---|---|---|---|
| polynomial of one | 20 | 10 | `Bout out 0 V=V(in)^2` (four/polynomial_2.sp) |
| polynomial of several | 19 | 9 | `Bout out 0 V=V(rf)*V(lo)` (hbac/ideal_multiplier.sp) |
| linear | 15 | 29 | `b3 o3 0 v={g*v(a)}` (op/bsource_brace_expr.sp) |
| smooth: quotients, exp, sqrt, tanh | 12 | 18 | `B1 o 0 V=ln(v(x))` (op/bsource_ln_zero_start.sp) |
| pieces: ?:, comparisons, min, max, abs | 5 | 9 | `b1 o1 0 v=sgn(v(a))` (dc/bsource_functions_ngspice.sp) |
| a table | 2 | 3 | `g3 0 o3 table {v(a)} = (0,0) (1,2) (2,2)` (hspice/behavioural_sources.sp) |
| of time or temperature alone | 2 | 2 | `b5 o5 0 v=temper` (hspice/behavioural_sources.sp) |
| POLY(2) of SPICE2 | 1 | 1 | `e2 o2 0 poly(2) a 0 b 0 1 2 3 4 5 6` (hspice/behavioural_sources.sp) |
| memory: ddt, idt, delay, frequency | 1 | 2 | `e1 b 0 laplace a 0 1 / 1 1e-3` (hspice/laplace_source.sp) |
| a constant | 1 | 1 | `Bfold folded 0 V={(-2)^3}` (multi_analysis/bsource_power_ngspice.sp) |

| element | decks or devices | different | shortest example |
|---|---|---|---|
| B | 51 | 44 | `b5 o5 0 v=temper` (hspice/behavioural_sources.sp) |
| R | 7 | 10 | `R2 out 0 '1000+0*v(out)'` (noise/behavioural_resistor_noiseless.sp) |
| C | 5 | 11 | `cd d 0 c='1n*v(ctl)'` (hspice/behavioural_capacitor_ctype0.sp) |
| E | 5 | 8 | `e1 o1 0 value={2*v(a)+1}` (hspice/behavioural_sources.sp) |
| G | 4 | 3 | `g1 0 if cur='0.1*v(lo)*v(rf)'` (hspice/hblin_noise.sp) |
| L | 2 | 7 | `ld d 0 l='1m*v(ctl)'` (hspice/behavioural_inductor_ltype.sp) |

| uses | decks or devices | different | shortest example |
|---|---|---|---|
| other nodes | 49 | 62 | `B1 o 0 V=ln(v(x))` (op/bsource_ln_zero_start.sp) |
| 1 control | 48 | 64 | `B1 o 0 V=ln(v(x))` (op/bsource_ln_zero_start.sp) |
| its own two nodes alone | 20 | 16 | `ca a 0 '1n*(1+0.5*v(a))'` (hspice/behavioural_capacitor_ctype0.sp) |
| 2 controls | 20 | 10 | `Bout out 0 V=V(rf)*V(lo)` (hbac/ideal_multiplier.sp) |
| exp, sqrt, pow, tanh ... | 12 | 18 | `B1 o 0 V=ln(v(x))` (op/bsource_ln_zero_start.sp) |
| min, max, abs, limit, u | 4 | 7 | `b1 o1 0 v=sgn(v(a))` (dc/bsource_functions_ngspice.sp) |
| 3 controls | 2 | 2 | `Bout out 0 V=V(rf)*(V(lo1)+V(lo2))` (hbac/multitone_multiplier.sp) |
| a current | 2 | 5 | `l1 p2 q {1m*(1+500*i(vs))}` (tran/behavioural_inductor.sp) |
| 4 or more controls | 1 | 2 | `rb x 0 r={1k+1*v(n1)+2*v(n2)+3*v(n3)+4*v(n4)+5*v(n5)+6*v(n6)+7*v(n7)+8*v(n8)}` (dc/bsource_split.sp) |
| a comparison | 1 | 2 | `bs5 s5 0 v=v(1) <= 1 ? 1 : v(1) <= 2 ? 2 : v(1) <= 3 ? 3 : v(1) <= 4 ? 4 : v(1) <= 5 ? 5 : v(1) <= 6 ? 6 : v(1 ...` (dc/bsource_split.sp) |
| ?: or if | 1 | 2 | `bs5 s5 0 v=v(1) <= 1 ? 1 : v(1) <= 2 ? 2 : v(1) <= 3 ? 3 : v(1) <= 4 ? 4 : v(1) <= 5 ? 5 : v(1) <= 6 ? 6 : v(1 ...` (dc/bsource_split.sp) |
| a table | 1 | 1 | `bs6 s6 0 v=pwl(v(1), -1,1, 0,0, 1,1, 2,4, 3,9, 4,16, 5,25, 6,36, 7,49, 8,64, 9,81, 10,100, 11,121, 12,144, 13, ...` (dc/bsource_split.sp) |
| temperature | 1 | 1 | `b5 o5 0 v=temper` (hspice/behavioural_sources.sp) |
| time | 1 | 1 | `b6 o6 0 v=time*1e3` (hspice/behavioural_time_delay.sp) |
| ddt, idt, delay, frequency | 1 | 2 | `e1 b 0 laplace a 0 1 / 1 1e-3` (hspice/laplace_source.sp) |

| served once the engine has, in this order | more | altogether |
|---|---|---|
| linear | 11 | 11 |
| of time or temperature alone | 1 | 12 |
| polynomial of one | 18 | 30 |
| polynomial of several | 19 | 49 |
| smooth: quotients, exp, sqrt, tanh | 11 | 60 |
| pieces: ?:, comparisons, min, max, abs | 4 | 64 |
| a table | 2 | 66 |
| memory: ddt, idt, delay, frequency | 1 | 67 |
