// D2 legacy records have 0..2 and zeros in spare BCD bits; D5 uses all five action bits.
function automatic [4:0] home8_timer_action(input [18:0] w);
 home8_timer_action={w[15:14],w[7],w[17:16]};
endfunction
function automatic [15:0] home8_timer_hm(input [18:0] w);
 home8_timer_hm={2'b0,w[13:8],1'b0,w[6:0]};
endfunction
function automatic [18:0] home8_timer_pack(input bit en,input [4:0] a,input [15:0] hm);
 home8_timer_pack={en,a[1:0],a[4:3],hm[13:8],a[2],hm[6:0]};
endfunction
function automatic [5:0] home8_timer_device_cmd(input [4:0] action);
 case(action)
  8:home8_timer_device_cmd=42;
  9:home8_timer_device_cmd=43;
  10:home8_timer_device_cmd=44;
  11:home8_timer_device_cmd=45;
  12:home8_timer_device_cmd=46;
  13:home8_timer_device_cmd=47;
  14:home8_timer_device_cmd=48;
  15:home8_timer_device_cmd=49;
  16:home8_timer_device_cmd=7;
  17:home8_timer_device_cmd=31;
  18:home8_timer_device_cmd=32;
  19:home8_timer_device_cmd=33;
  20:home8_timer_device_cmd=35;
  21:home8_timer_device_cmd=34;
  22:home8_timer_device_cmd=37;
  23:home8_timer_device_cmd=36;
  24:home8_timer_device_cmd=39;
  25:home8_timer_device_cmd=38;
  26:home8_timer_device_cmd=41;
  27:home8_timer_device_cmd=40;
  default:home8_timer_device_cmd=0;
 endcase
endfunction
