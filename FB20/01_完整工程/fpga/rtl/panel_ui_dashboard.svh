// 128x64 monochrome dashboard adapted from the supplied HTML prototype.
function automatic bit tiny_pixel(input [7:0] code,input [2:0] tx,ty);
 reg [34:0] bits;begin case(code)
 8'd48:bits=35'b01110100011001110101110011000101110;
 8'd49:bits=35'b00100011000010000100001000010001110;
 8'd50:bits=35'b01110100010000100010001000100011111;
 8'd51:bits=35'b11110000010000101110000010000111110;
 8'd52:bits=35'b00010001100101010010111110001000010;
 8'd53:bits=35'b11111100001000011110000010000111110;
 8'd54:bits=35'b01110100001000011110100011000101110;
 8'd55:bits=35'b11111000010001000100010000100001000;
 8'd56:bits=35'b01110100011000101110100011000101110;
 8'd57:bits=35'b01110100011000101111000010000101110;
 8'd58:bits=35'b00000001000010000000001000010000000;
 8'd45:bits=35'b00000000000000011111000000000000000;
 8'd65:bits=35'b01110100011000111111100011000110001;
 8'd66:bits=35'b11110100011000111110100011000111110;
 8'd67:bits=35'b01111100001000010000100001000001111;
 8'd68:bits=35'b11110100011000110001100011000111110;
 8'd69:bits=35'b11111100001000011110100001000011111;
 8'd70:bits=35'b11111100001000011110100001000010000;
 8'd73:bits=35'b01110001000010000100001000010001110;
 8'd75:bits=35'b10001100101010011000101001001010001;
 8'd76:bits=35'b10000100001000010000100001000011111;
 8'd77:bits=35'b10001110111010110101100011000110001;
 8'd78:bits=35'b10001110011010110011100011000110001;
 8'd79:bits=35'b01110100011000110001100011000101110;
 8'd82:bits=35'b11110100011000111110101001001010001;
 8'd83:bits=35'b01111100001000001110000010000111110;
 8'd84:bits=35'b11111001000010000100001000010000100;
 8'd85:bits=35'b10001100011000110001100011000101110;
 8'd86:bits=35'b10001100011000110001100010101000100;
 8'd87:bits=35'b10001100011000110101101011010101010;
 8'd89:bits=35'b10001100010101000100001000010000100;
 8'd47:bits=35'b00001000100001000100010000100010000;
 default:bits=0;endcase
 tiny_pixel=(tx<5 && ty<7) ? bits[34-5*ty-tx] : 0;end
endfunction


`include "panel_oled_assets.svh"
function automatic bit dashboard_pixel(input [6:0] x,input [5:0] y);
 reg b,in_tile,on_state;
 reg [15:0] label_pair,scene_pair;
 reg [1:0] level;
 reg [7:0] ch;
 reg [3:0] digit;
 // Coordinates are bounded by the 128x64 display; keep arithmetic at that width.
 reg [6:0] px; reg [5:0] py; reg col,row; reg [2:0] idx,seg;
 begin
 b=0;in_tile=0;on_state=0;label_pair=0;level=0;ch=0;digit=0;
 px=0;py=0;col=0;row=0;idx=0;seg=0;
 case(snapshot.scene)
  0:scene_pair={M_666E,M_901A};1:scene_pair={M_7761,M_7720};2:scene_pair={M_79BB,M_5BB6};
  3:scene_pair={M_56DE,M_5BB6};4:scene_pair={M_4F1A,M_5BA2};5:scene_pair={M_89C2,M_5F71};
  6:scene_pair={M_8D77,M_591C};default:scene_pair={M_70F9,M_996A};
 endcase
 if(y<13)begin
  if(y==12)b=1;
  else if(x>=2 && x<22 && y>=1 && y<11)b=mini_pair(scene_pair,5'(x-2),4'(y-1));
  else if(x>=26 && x<36 && y>=1 && y<11)b=mini_pixel(snapshot.wake_required ? M_5524:M_5E38,4'(x-26),4'(y-1));
  else if(x>=40 && x<47 && y>=3 && y<10)begin
   px=x-40;py=y-3;
   b=(px<2 && py>=2 && py<=4) || (px>=2 && px<=4 && py>=4-px && py<=px+2);
   if(snapshot.speech)b=b || px==6 && py>=1 && py<=5;
  end else if(x==50 && y>=5 && y<8)b=!snapshot.muted;
  else if(x>=54 && x<56 && y>=5 && y<7)b=snapshot.asr_synced;
  else if(x>=62 && x<74)begin
   px=x-7'd62;seg=px/7'd3;px=px%7'd3;
   b=px<2 && y>=9-(seg+1)*2 && y<=9 && snapshot.brightness>=seg;
  end else if(x>=80 && y>=2 && y<9)begin
   px=x-7'd80;idx=px/7'd6;px=px%7'd6;
   case(idx)
    0:digit=snapshot.time_bcd[23:20];1:digit=snapshot.time_bcd[19:16];
    2,5:digit=10;3:digit=snapshot.time_bcd[15:12];4:digit=snapshot.time_bcd[11:8];
    6:digit=snapshot.time_bcd[7:4];default:digit=snapshot.time_bcd[3:0];
   endcase
   ch=digit==10 ? 58:snapshot.time_valid ? 48+digit:45;
   b=tiny_pixel(ch,3'(px),3'(y-2));
  end
 end else if(y<47 && x<39)begin
  row=y>=30;py=y-(row ? 30:14);level=row ? snapshot.living:snapshot.light;
  if(x<16 && y>=14)b=bulb_sprite(level!=0,4'(x),4'(py));
  else if(x>=17 && x<37 && py<10)b=mini_pair(row ? {M_5BA2,M_706F}:{M_5367,M_706F},5'(x-17),4'(py));
  if(x>=17 && x<36 && py>=11 && py<15)begin
   px=x-7'd17;seg=px/7'd7;px=px%7'd7;
   b=px<5 && (level>seg || px==0 || px==4 || py==11 || py==14);
  end
 end else if(y<47 && x>=40 && x<78)begin
  if(x>=47 && x<71 && y>=14 && y<38)b=fan_sprite(snapshot.fan==0 ? 2'd0:snapshot.motion,5'(x-47),5'(y-14));
  else if(y>=39 && y<46)begin
   if(x>=47 && x<53)b=tiny_pixel(8'd70,3'(x-47),3'(y-39));
   else if(x>=59 && x<65)b=tiny_pixel(8'd48+snapshot.fan,3'(x-59),3'(y-39));
  end
 end else if(y<47 && x>=80 && x<127)begin
  col=x>=104;row=y>=30;idx={row,col};px=x-(col ? 104:80);py=y-(row ? 30:13);
  on_state=snapshot.relays[idx];
  b=on_state || px==0 || px==22 || py==0 || py==16;
  case(idx)0:label_pair={M_63D2,M_5EA7};1:label_pair={M_5BA2,M_5385};2:label_pair={M_5395,M_6240};default:label_pair={M_53A8,M_623F};endcase
  if(px>=2 && px<22 && py<10)b=mini_pair(label_pair,5'(px-2),4'(py)) ^ on_state;
  else if(px>=3 && px<21 && py>=10 && py<17)begin
   idx=(px-7'd3)/7'd6;
   ch=on_state ? (idx==0 ? 8'd79:idx==1 ? 8'd78:8'd32):(idx==0 ? 8'd79:8'd70);
   b=tiny_pixel(ch,3'((px-7'd3)%7'd6),3'(py-10)) ^ on_state;
  end
 end
 dashboard_pixel=b;
 end
endfunction

`include "panel_oled_home_ref.svh"
function automatic bit home_reference_pixel(input [6:0] x, input [5:0] y);
 reg bitv; reg [6:0] dx; reg [5:0] dy;
 reg rightcol,bottomrow; reg [1:0] relay_display,relay_physical,level;
 reg [3:0] clock_code; reg [2:0] index;
 reg [7:0] glyph; reg [3:0] glyph_x;
 begin
  bitv=0;dx=0;dy=0;rightcol=0;bottomrow=0;relay_display=0;relay_physical=0;level=0;
  clock_code=0;index=0;glyph=0;glyph_x=0;
  if(y<12) begin
   if(x==7'd33 && y<11)
    bitv=home_ref_mode(!snapshot.wake_required,5'd31,y[3:0]) |
         home_ref_speaker({snapshot.speech,snapshot.motion[1]},3'd0,y[3:0]);
   else if(x>=2 && x<33 && y<11) bitv=home_ref_mode(!snapshot.wake_required,5'(x-2),y[3:0]);
   else if(x>=34 && x<40 && y<9) bitv=home_ref_speaker({snapshot.speech,snapshot.motion[1]},3'(x-33),y[3:0]);
   else if(x>=41 && x<69) bitv=home_ref_scene(snapshot.scene,5'(x-41),y[3:0]);
   else if(x>=79 && x<127 && y>=2 && y<9) begin
    dx=x-7'd79;
    if(dx>=42)begin index=7;dx=dx-7'd42;end
    else if(dx>=36)begin index=6;dx=dx-7'd36;end
    else if(dx>=30)begin index=5;dx=dx-7'd30;end
    else if(dx>=24)begin index=4;dx=dx-7'd24;end
    else if(dx>=18)begin index=3;dx=dx-7'd18;end
    else if(dx>=12)begin index=2;dx=dx-7'd12;end
    else if(dx>=6)begin index=1;dx=dx-7'd6;end
    case(index)
     0:clock_code=snapshot.time_bcd[23:20];1:clock_code=snapshot.time_bcd[19:16];
     2,5:clock_code=10;3:clock_code=snapshot.time_bcd[15:12];4:clock_code=snapshot.time_bcd[11:8];
     6:clock_code=snapshot.time_bcd[7:4];default:clock_code=snapshot.time_bcd[3:0];
    endcase
    if(!snapshot.time_valid && index!=2 && index!=5)clock_code=11;
    bitv=home_ref_ascii(clock_code,dx[2:0],3'(y-2));
   end
  end else if(y>=13 && y<52) begin
   if(x>=3 && x<33 && y<51)bitv=home_ref_fan({snapshot.fan,snapshot.motion},5'(x-3),6'(y-13));
   else if(x>=35 && x<72)begin
    bottomrow=y>=34;dy=y-(bottomrow ? 6'd34:6'd13);level=bottomrow ? snapshot.living:snapshot.light;
    if(dy<18)bitv=home_ref_light({bottomrow,level,snapshot.motion},6'(x-35),dy[4:0]);
   end else if(x>=75 && x<125)begin
    rightcol=x>=101;bottomrow=y>=34;dx=x-(rightcol ? 7'd101:7'd75);dy=y-(bottomrow ? 6'd34:6'd13);
    relay_display={bottomrow,rightcol};
    // The HTML shows bedroom/kitchen/living/bath; the unchanged board uses bedroom/living/bath/kitchen.
    case(relay_display)
     0:relay_physical=0;1:relay_physical=3;2:relay_physical=1;default:relay_physical=2;
    endcase
    if(dx<24 && dy<18)bitv=home_ref_room({relay_display,snapshot.relays[relay_physical],snapshot.motion},dx[4:0],dy[4:0]);
   end
  end else if(y>=53) begin
   if(x>=3 && x<33)bitv=home_ref_prefix(1'b0,5'(x-3),4'(y-53));

  end
  home_reference_pixel=bitv;
 end
endfunction



`include "panel_oled_multipage_assets.svh"
// Keep content and controls on the existing snapshot. Only decorations get an offset.
function automatic [6:0] oled_tab_center(input [2:0] page_id);
 case(page_id)
  0:oled_tab_center=16;1:oled_tab_center=35;2:oled_tab_center=54;
  3:oled_tab_center=73;4:oled_tab_center=92;default:oled_tab_center=111;
 endcase
endfunction
function automatic bit oled_page_rail(input [6:0] x);
 reg [6:0] d;
 begin
  d=x-oled_tab_x;
  oled_page_rail=(x>=oled_tab_x && d<=6) ||
     (x==16 || x==35 || x==54 || x==73 || x==92 || x==111);
 end
endfunction

wire [2:0] shown_scene_pick = ENABLE_NAV ? snapshot.nav[5:3] : snapshot.scene;
function automatic bit scene_overview_pixel(input [6:0] x,input [5:0] y);
 reg v,side; reg [6:0] ox; reg [5:0] oy; reg [2:0] sc;
 begin
 v=0;ox=0;oy=0;sc=shown_scene_pick;side=0;
 if(y>=13 && y<45) begin
  if(x<37)begin ox=2;oy=15;sc=shown_scene_pick-3'd1;side=1;end
  else if(x>=91)begin ox=94;oy=15;sc=shown_scene_pick+3'd1;side=1;end
  else begin ox=oled_scene_x-7'd8;oy=oled_scene_y-6'd8;end
  if(x>=ox && x<ox+7'd32 && y>=oy && y<oy+6'd32)
    v=scheme_scene_icon({sc,oled_icon_phase,side},5'(x-ox),5'(y-oy));
  if(y>=43 && y<=44 && x>=58 && x<70)v=1;
 end
 scene_overview_pixel=v;
 end
endfunction
function automatic [3:0] oled_clock_digit(input [23:0] time_value,input [2:0] index);
 case(index)
 0:oled_clock_digit=time_value[23:20]; 1:oled_clock_digit=time_value[19:16];
 2,5:oled_clock_digit=10; 3:oled_clock_digit=time_value[15:12];
 4:oled_clock_digit=time_value[11:8]; 6:oled_clock_digit=time_value[7:4];
 default:oled_clock_digit=time_value[3:0];
 endcase
endfunction
function automatic bit editor_clock_pixel(input [6:0] x,input [5:0] y);
 reg [6:0] dx; reg [2:0] col; reg [3:0] digit;
 reg active_field,b;
 begin
  b=0;dx=0;col=0;digit=0;active_field=0;
  if((y>=25 && y<28) || (y>=47 && y<50))begin
   case(snapshot.setup_field)
    0:dx=7'd28;1:dx=7'd64;default:dx=7'd100;
   endcase
   if(y==25 || y==49)b=x==dx;
   else if(y==26 || y==48)b=x>=dx-7'd1 && x<=dx+7'd1;
   else b=x>=dx-7'd2 && x<=dx+7'd2;
  end else if(x>=17 && x<113 && y>=28 && y<46)begin
   dx=x-7'd17;
   if(dx>=84)begin col=7;dx=dx-7'd84;end
   else if(dx>=72)begin col=6;dx=dx-7'd72;end
   else if(dx>=60)begin col=5;dx=dx-7'd60;end
   else if(dx>=48)begin col=4;dx=dx-7'd48;end
   else if(dx>=36)begin col=3;dx=dx-7'd36;end
   else if(dx>=24)begin col=2;dx=dx-7'd24;end
   else if(dx>=12)begin col=1;dx=dx-7'd12;end
   digit=oled_clock_digit(snapshot.setup_time,col);
   active_field=(snapshot.setup_field==0 && col<2) ||
    (snapshot.setup_field==1 && (col==3 || col==4)) || (snapshot.setup_field==2 && col>=6);
   b=active_field;
   if(dx<10 && y>=29 && y<43)
     b=active_field ^ home_ref_ascii(digit,3'(dx>>1),3'((y-6'd29)>>1));
  end
  editor_clock_pixel=b;
 end
endfunction


// High-contrast brackets: white 2px corner on the outside with a dark
// 1px inset, so focus remains readable on both dark and reversed room cards.
function automatic [1:0] oled_focus_mark(input [2:0] sel,input [6:0] x,input [5:0] y);
 reg [6:0] lo_x,hi_x,dx;
 reg [5:0] lo_y,hi_y,dy;
 begin
  lo_x=0;hi_x=0;lo_y=0;hi_y=0;dx=0;dy=0;
  case(sel)
   0:begin lo_x=1;hi_x=33;lo_y=13;hi_y=51;end
   1:begin lo_x=34;hi_x=72;lo_y=13;hi_y=31;end
   2:begin lo_x=34;hi_x=72;lo_y=34;hi_y=52;end
   3:begin lo_x=74;hi_x=99;lo_y=13;hi_y=31;end
   4:begin lo_x=100;hi_x=125;lo_y=13;hi_y=31;end
   5:begin lo_x=74;hi_x=99;lo_y=34;hi_y=52;end
   6:begin lo_x=100;hi_x=125;lo_y=34;hi_y=52;end
   default:;
  endcase
  oled_focus_mark=0;
  if(sel<7 && x>=lo_x && x<=hi_x && y>=lo_y && y<=hi_y) begin
   dx=x-lo_x <= hi_x-x ? x-lo_x : hi_x-x;
   dy=y-lo_y <= hi_y-y ? y-lo_y : hi_y-y;
   if((dx<=1 && dy<=5) || (dy<=1 && dx<=6))oled_focus_mark=2'b11;
   else if((dx==2 && dy>=2 && dy<=5)||(dy==2 && dx>=2 && dx<=6))oled_focus_mark=2'b10;
  end
 end
endfunction

// Compact 11x11 glyphs with one-column and one-row separation.
function automatic bit home8_confirm_font_pixel(input [4:0] glyph,input [3:0] gx,input [3:0] yy);
 reg [10:0] bits; begin
 case ({glyph,yy})
  9'd16:bits=11'h008;
  9'd17:bits=11'h3e8;
  9'd18:bits=11'h288;
  9'd19:bits=11'h288;
  9'd20:bits=11'h3ec;
  9'd21:bits=11'h22e;
  9'd22:bits=11'h3ea;
  9'd23:bits=11'h288;
  9'd24:bits=11'h288;
  9'd25:bits=11'h3e8;
  9'd26:bits=11'h008;
  9'd33:bits=11'h020;
  9'd34:bits=11'h3fe;
  9'd35:bits=11'h202;
  9'd36:bits=11'h1fc;
  9'd37:bits=11'h088;
  9'd38:bits=11'h1fc;
  9'd39:bits=11'h020;
  9'd40:bits=11'h1fc;
  9'd41:bits=11'h020;
  9'd42:bits=11'h020;
  9'd48:bits=11'h100;
  9'd49:bits=11'h13f;
  9'd50:bits=11'h144;
  9'd51:bits=11'h3c4;
  9'd52:bits=11'h384;
  9'd53:bits=11'h104;
  9'd54:bits=11'h104;
  9'd55:bits=11'h184;
  9'd56:bits=11'h1c4;
  9'd57:bits=11'h204;
  9'd58:bits=11'h218;
  9'd65:bits=11'h020;
  9'd66:bits=11'h3fe;
  9'd67:bits=11'h242;
  9'd68:bits=11'h0f8;
  9'd69:bits=11'h3d8;
  9'd70:bits=11'h070;
  9'd71:bits=11'h3de;
  9'd72:bits=11'h3fe;
  9'd73:bits=11'h104;
  9'd74:bits=11'h104;
  9'd80:bits=11'h3fe;
  9'd81:bits=11'h200;
  9'd82:bits=11'h2fe;
  9'd83:bits=11'h210;
  9'd84:bits=11'h210;
  9'd85:bits=11'h210;
  9'd86:bits=11'h210;
  9'd87:bits=11'h210;
  9'd88:bits=11'h210;
  9'd89:bits=11'h070;
  9'd96:bits=11'h1fc;
  9'd97:bits=11'h104;
  9'd98:bits=11'h194;
  9'd99:bits=11'h154;
  9'd100:bits=11'h124;
  9'd101:bits=11'h334;
  9'd102:bits=11'h254;
  9'd103:bits=11'h2cc;
  9'd104:bits=11'h283;
  9'd105:bits=11'h202;
  9'd112:bits=11'h020;
  9'd113:bits=11'h1fe;
  9'd114:bits=11'h302;
  9'd115:bits=11'h3fe;
  9'd116:bits=11'h200;
  9'd117:bits=11'h3fe;
  9'd118:bits=11'h2aa;
  9'd119:bits=11'h26a;
  9'd120:bits=11'h26e;
  9'd121:bits=11'h3ba;
  9'd122:bits=11'h666;
  9'd128:bits=11'h020;
  9'd129:bits=11'h020;
  9'd130:bits=11'h3fe;
  9'd131:bits=11'h222;
  9'd132:bits=11'h3fe;
  9'd133:bits=11'h222;
  9'd134:bits=11'h222;
  9'd135:bits=11'h3fe;
  9'd136:bits=11'h021;
  9'd137:bits=11'h023;
  9'd138:bits=11'h03e;
  9'd144:bits=11'h3de;
  9'd145:bits=11'h252;
  9'd146:bits=11'h252;
  9'd147:bits=11'h3de;
  9'd148:bits=11'h04c;
  9'd149:bits=11'h3fe;
  9'd150:bits=11'h18c;
  9'd151:bits=11'h3de;
  9'd152:bits=11'h252;
  9'd153:bits=11'h252;
  9'd154:bits=11'h3de;
  9'd160:bits=11'h3fe;
  9'd161:bits=11'h200;
  9'd162:bits=11'h2f2;
  9'd163:bits=11'h296;
  9'd164:bits=11'h2d6;
  9'd165:bits=11'h2d6;
  9'd166:bits=11'h2d6;
  9'd167:bits=11'h2d6;
  9'd168:bits=11'h242;
  9'd169:bits=11'h6e2;
  9'd170:bits=11'h196;
  9'd176:bits=11'h046;
  9'd177:bits=11'h39c;
  9'd178:bits=11'h210;
  9'd179:bits=11'h3d0;
  9'd180:bits=11'h25f;
  9'd181:bits=11'h254;
  9'd182:bits=11'h3d4;
  9'd183:bits=11'h214;
  9'd184:bits=11'h224;
  9'd185:bits=11'h624;
  9'd186:bits=11'h424;
  9'd192:bits=11'h3fe;
  9'd193:bits=11'h200;
  9'd194:bits=11'h3f2;
  9'd195:bits=11'h202;
  9'd196:bits=11'h2fe;
  9'd197:bits=11'h2a2;
  9'd198:bits=11'h2ea;
  9'd199:bits=11'h2aa;
  9'd200:bits=11'h2a2;
  9'd201:bits=11'h2f2;
  9'd202:bits=11'h5ce;
  9'd208:bits=11'h020;
  9'd209:bits=11'h1fe;
  9'd210:bits=11'h202;
  9'd211:bits=11'h3fe;
  9'd212:bits=11'h210;
  9'd213:bits=11'h3fe;
  9'd214:bits=11'h220;
  9'd215:bits=11'h27c;
  9'd216:bits=11'h244;
  9'd217:bits=11'h2c4;
  9'd218:bits=11'h11c;
  9'd225:bits=11'h110;
  9'd226:bits=11'h3fe;
  9'd227:bits=11'h2ac;
  9'd228:bits=11'h1fc;
  9'd229:bits=11'h020;
  9'd230:bits=11'h3fe;
  9'd231:bits=11'h008;
  9'd232:bits=11'h3fe;
  9'd233:bits=11'h088;
  9'd234:bits=11'h0c8;
  9'd241:bits=11'h108;
  9'd242:bits=11'h37e;
  9'd243:bits=11'h208;
  9'd244:bits=11'h188;
  9'd245:bits=11'h17f;
  9'd246:bits=11'h304;
  9'd247:bits=11'h17e;
  9'd248:bits=11'h124;
  9'd249:bits=11'h124;
  9'd250:bits=11'h104;
  9'd257:bits=11'h010;
  9'd258:bits=11'h3bc;
  9'd259:bits=11'h12c;
  9'd260:bits=11'h27e;
  9'd261:bits=11'h3aa;
  9'd262:bits=11'h2be;
  9'd263:bits=11'h6aa;
  9'd264:bits=11'h2be;
  9'd265:bits=11'h2ea;
  9'd266:bits=11'h3ca;
  9'd272:bits=11'h008;
  9'd273:bits=11'h108;
  9'd274:bits=11'h088;
  9'd275:bits=11'h008;
  9'd276:bits=11'h708;
  9'd277:bits=11'h118;
  9'd278:bits=11'h118;
  9'd279:bits=11'h114;
  9'd280:bits=11'h1f4;
  9'd281:bits=11'h1a2;
  9'd282:bits=11'h042;
  9'd288:bits=11'h3fe;
  9'd289:bits=11'h088;
  9'd290:bits=11'h088;
  9'd291:bits=11'h088;
  9'd292:bits=11'h3fe;
  9'd293:bits=11'h088;
  9'd294:bits=11'h088;
  9'd295:bits=11'h188;
  9'd296:bits=11'h308;
  9'd297:bits=11'h208;
  9'd304:bits=11'h020;
  9'd305:bits=11'h020;
  9'd306:bits=11'h1fe;
  9'd307:bits=11'h102;
  9'd308:bits=11'h1fe;
  9'd309:bits=11'h100;
  9'd310:bits=11'h3fe;
  9'd311:bits=11'h282;
  9'd312:bits=11'h282;
  9'd313:bits=11'h2fe;
  9'd314:bits=11'h082;
  9'd320:bits=11'h004;
  9'd321:bits=11'h088;
  9'd322:bits=11'h088;
  9'd323:bits=11'h3fe;
  9'd324:bits=11'h020;
  9'd325:bits=11'h020;
  9'd326:bits=11'h3fe;
  9'd327:bits=11'h070;
  9'd328:bits=11'h058;
  9'd329:bits=11'h18c;
  9'd330:bits=11'h302;
  9'd337:bits=11'h17e;
  9'd338:bits=11'h012;
  9'd339:bits=11'h212;
  9'd340:bits=11'h2fe;
  9'd341:bits=11'h232;
  9'd342:bits=11'h272;
  9'd343:bits=11'h2d2;
  9'd344:bits=11'h312;
  9'd345:bits=11'h232;
  9'd346:bits=11'h206;
 default:bits=0;endcase
 home8_confirm_font_pixel=gx<11 && yy<11 && bits[10-gx];
 end
endfunction
function automatic bit home8_named_confirm_pixel(input [2:0] slot,input [5:0] xx,input [3:0] yy);
 reg [2:0] cellid; reg [3:0] gx; reg [4:0] glyph; begin
 if(xx<12)begin cellid=0;gx=xx[3:0];end
 else if(xx<24)begin cellid=1;gx=4'(xx-12);end
 else if(xx<36)begin cellid=2;gx=4'(xx-24);end
 else begin cellid=3;gx=4'(xx-36);end
 glyph=0;
 case ({slot,cellid})
  6'd0:glyph=5'd1;
  6'd1:glyph=5'd2;
  6'd2:glyph=5'd3;
  6'd8:glyph=5'd4;
  6'd9:glyph=5'd5;
  6'd10:glyph=5'd3;
  6'd16:glyph=5'd6;
  6'd17:glyph=5'd7;
  6'd24:glyph=5'd1;
  6'd25:glyph=5'd2;
  6'd26:glyph=5'd8;
  6'd27:glyph=5'd9;
  6'd32:glyph=5'd4;
  6'd33:glyph=5'd5;
  6'd34:glyph=5'd8;
  6'd35:glyph=5'd9;
  6'd40:glyph=5'd10;
  6'd41:glyph=5'd11;
  6'd42:glyph=5'd8;
  6'd43:glyph=5'd9;
  6'd48:glyph=5'd12;
  6'd49:glyph=5'd13;
  6'd50:glyph=5'd8;
  6'd51:glyph=5'd9;
 default:glyph=0;endcase
 home8_named_confirm_pixel=xx<48 && home8_confirm_font_pixel(glyph,gx,yy);
 end
endfunction
function automatic bit home8_confirm_header_pixel(input bit action,input bit open,input [5:0] xx,input [3:0] yy);
 reg [2:0] cellid;reg [3:0] gx;reg [4:0] glyph; begin
 if(xx<12)begin cellid=0;gx=xx[3:0];end
 else if(xx<24)begin cellid=1;gx=4'(xx-12);end
 else if(xx<36)begin cellid=2;gx=4'(xx-24);end
 else begin cellid=3;gx=4'(xx-36);end
 glyph=0;
 if(action) begin
   case(cellid)
    3'd0: glyph=open?5'd18:5'd20;
    3'd1: glyph=open?5'd19:5'd21;
    default:glyph=0; endcase
 end else begin
   case(cellid)
    3'd0: glyph=5'd14;
    3'd1: glyph=5'd15;
    3'd2: glyph=5'd16;
    3'd3: glyph=5'd17;
    default:glyph=0; endcase
 end
 home8_confirm_header_pixel=home8_confirm_font_pixel(glyph,gx,yy);
 end
endfunction
// Dedicated OLED notice strings: at most five complete 16px glyph cells.
localparam [63:0] TEXT_POP_READFAIL=64'h3D7BAF3AB1000000; // 存档读失败
localparam [63:0] TEXT_POP_WRITEFAIL=64'h3D7B193AB1000000; // 存档写失败
localparam [63:0] TEXT_POP_ACKTIME=64'h1916B37100000000; // 写入超时
localparam [63:0] TEXT_POP_VERIFYREAD=64'h32AF3AB100000000; // 回读失败
localparam [63:0] TEXT_POP_MISMATCH=64'h7ACA0301A0000000; // 校验不一致
localparam [63:0] TEXT_POP_VOICEFAULT=TEXT_FAULT; // 识别异常
localparam [63:0] TEXT_POP_BUSY=64'h34739E2104000000; // 场景联动中
localparam [63:0] TEXT_POP_PARAMTIMEOUT=64'h7B0CB37100000000; // 档位超时
// One short reason, no legacy title/footer. Non-voice faults keep their detail.
function automatic [63:0] oled_notice_reason(input view_t v);
 begin
  if(PRIORITY_ASR_FAULT && v.status==`UI_VOICE_FAULT) oled_notice_reason=TEXT_FAULT;
  else if(v.store_error) case(v.store_reason)
   1:oled_notice_reason=TEXT_POP_READFAIL;2:oled_notice_reason=TEXT_POP_WRITEFAIL;
   3:oled_notice_reason=TEXT_POP_ACKTIME;4:oled_notice_reason=TEXT_POP_VERIFYREAD;
   5:oled_notice_reason=TEXT_POP_MISMATCH;default:oled_notice_reason=TEXT_JOURNAL_ERROR;
  endcase
  else if(v.fan_feedback==`FB_FAULT)
   oled_notice_reason=v.fan_reason==`FB_NO_START ? TEXT_FAN_NO_START : TEXT_FAN_STOPPED;
  else case(v.status)
   `UI_VOICE_FAULT:oled_notice_reason=TEXT_POP_VOICEFAULT;
   `UI_UNKNOWN:oled_notice_reason=TEXT_UNKNOWN;
   `UI_UNSUPPORTED:oled_notice_reason=64'hA737036A61000000;
   `UI_QUIET:oled_notice_reason=v.quiet ? TEXT_QUIET : TEXT_UNKNOWN;
   `UI_BAD_LEVEL:oled_notice_reason=TEXT_BAD_LEVEL;
   `UI_NO_ACTION,`UI_CONFIRM:oled_notice_reason=TEXT_NO_ACTION;
   `UI_PARAM_TIMEOUT:oled_notice_reason=TEXT_POP_PARAMTIMEOUT;
   `UI_MANUAL:oled_notice_reason=TEXT_MANUAL;
   `UI_BUSY:oled_notice_reason=TEXT_POP_BUSY;
   `UI_CANCELLED:oled_notice_reason=TEXT_CANCELLED;
   default:oled_notice_reason=TEXT_UNKNOWN;
  endcase
 end
endfunction

function automatic bit home8_timer_web_pixel(input [5:0] x,input [3:0] y);
 reg [1:0] ch;reg [3:0] gx;reg [10:0] bits;begin
 if(x<12)begin ch=0;gx=x[3:0];end
 else if(x<24)begin ch=1;gx=4'(x-12);end
 else if(x<36)begin ch=2;gx=4'(x-24);end
 else begin ch=3;gx=4'(x-36);end
 case({ch,y})
  6'd0:bits=11'h7fe;
  6'd1:bits=11'h402;
  6'd2:bits=11'h646;
  6'd3:bits=11'h5aa;
  6'd4:bits=11'h59a;
  6'd5:bits=11'h592;
  6'd6:bits=11'h59a;
  6'd7:bits=11'h66a;
  6'd8:bits=11'h626;
  6'd9:bits=11'h402;
  6'd10:bits=11'h40e;
  6'd16:bits=11'h7ff;
  6'd17:bits=11'h040;
  6'd18:bits=11'h040;
  6'd19:bits=11'h3fc;
  6'd20:bits=11'h204;
  6'd21:bits=11'h224;
  6'd22:bits=11'h224;
  6'd23:bits=11'h244;
  6'd24:bits=11'h070;
  6'd25:bits=11'h18c;
  6'd26:bits=11'h602;
  6'd32:bits=11'h47c;
  6'd33:bits=11'h244;
  6'd34:bits=11'h244;
  6'd35:bits=11'h087;
  6'd36:bits=11'h600;
  6'd37:bits=11'h2fe;
  6'd38:bits=11'h244;
  6'd39:bits=11'h228;
  6'd40:bits=11'h338;
  6'd41:bits=11'h26c;
  6'd42:bits=11'h183;
  6'd48:bits=11'h7fe;
  6'd49:bits=11'h492;
  6'd50:bits=11'h7fe;
  6'd52:bits=11'h7fe;
  6'd53:bits=11'h204;
  6'd54:bits=11'h3fc;
  6'd55:bits=11'h204;
  6'd56:bits=11'h3fc;
  6'd57:bits=11'h204;
  6'd58:bits=11'h7ff;

 default:bits=0;endcase
 home8_timer_web_pixel=x<48 && gx<11 && bits[10-gx];
 end
endfunction
function automatic [2:0] home8_timer_device_index(input [4:0] action);
 if(action<12)home8_timer_device_index=0;
 else if(action<16)home8_timer_device_index=1;
 else if(action<20)home8_timer_device_index=2;
 else home8_timer_device_index=3+3'((action-20)>>1);
endfunction
// Compact the active list, retaining the original physical-key shortcut ID.
function automatic [2:0] confirm_nth(input [6:0] mask,input [2:0] ordinal);
 reg [2:0] idx;
 begin
  confirm_nth=7; idx=0;
  for(integer i=0;i<7;i=i+1)if(mask[i])begin
   if(idx==ordinal)confirm_nth=3'(i);
   idx=idx+3'd1;
  end
 end
endfunction
function automatic [2:0] confirm_total(input [6:0] mask);
 begin
  confirm_total=0;
  for(integer i=0;i<7;i=i+1)confirm_total=confirm_total+{2'd0,mask[i]};
 end
endfunction
function automatic bit c_pixel(input [6:0] x,input [5:0] y);
 reg bitv,draw_text,inverse,tile_on,native_text;
 reg [63:0] current_scene_name;
 reg [2:0] pixel_page; reg [3:0] pixel_status;
 reg [1:0] confirm_count,confirm_index; reg [6:0] card_origin;
  reg [1:0] slot_draw; reg [6:0] slot_x; reg [5:0] selector_y;
  reg [2:0] candidate_total,candidate_slot,candidate_ordinal;
  reg [5:0] list_y,yd;
 reg [1:0] current_gear,requested_gear;
 reg [4:0] gear_chip_x;
 reg [6:0] tx; reg [5:0] ty; reg [2:0] cell_idx;
 reg [7:0] selected_glyph,char_code;
 reg [3:0] gx,gy;
 reg [63:0] text_line,ascii_line;
 reg [1:0] dev,row,index,focus_mark;
 reg [3:0] digit;
 integer px,py,cell_id,segment;
 begin
  pixel_page=c_page;
  pixel_status=snapshot.status;
  if(confirm_modal) begin
   pixel_page=confirm_modal_inner(x,y) ? C_CONFIRM : confirm_background_page;
   if(!confirm_modal_inner(x,y))pixel_status=`UI_HOME;
  end else if (LCD_MODE==2 && (notice_modal || !oled_inline_status(pixel_status)))begin
   // Preserve selected page behind the dimmed/softened overlay.
   pixel_status=`UI_HOME;
  end
  bitv=0;draw_text=0;inverse=0;selected_glyph=0;
  confirm_count=0;confirm_index=0;card_origin=0;
  tx=0;ty=0;native_text=0;cell_idx=0;slot_draw=0;slot_x=0;selector_y=0;candidate_total=0;candidate_slot=7;candidate_ordinal=0;list_y=0;yd=0;
  case(shown_scene_pick)
   0:current_scene_name=OLED_WORD_SC0;1:current_scene_name=OLED_WORD_SC1;
   2:current_scene_name=OLED_WORD_SC2;3:current_scene_name=OLED_WORD_SC3;
   4:current_scene_name=OLED_WORD_SC4;5:current_scene_name=OLED_WORD_SC5;
   6:current_scene_name=OLED_WORD_SC6;default:current_scene_name=OLED_WORD_SC7;
  endcase
  gx=x[3:0];gy=y[3:0];
  current_gear=snapshot.parameter_is_fan ? snapshot.fan : snapshot.light;
  requested_gear=x>=96 ? 2'd3 : x>=72 ? 2'd2 : 2'd1;
  gear_chip_x=x>=96 ? 5'(x-96) : x>=72 ? 5'(x-72) : 5'(x-48);
  text_line=0;ascii_line=0;char_code=0;dev=0;row=0;index=0;digit=0;tile_on=0;
  px=0;py=0;cell_id=0;segment=0;
  focus_mark=ENABLE_NAV ? oled_focus_mark(snapshot.nav[2:0],x,y):2'b00;


  if(manual_badge_visible && x>=62 && y>=46)begin
   tx=x-7'd63;gy=4'(y-47);gx=tx[3:0];
   bitv=(x==62 || x==127 || y==46 || y==63);
   if(x>62 && x<127 && y>46 && y<63)begin
    draw_text=1;selected_glyph=TEXT_MANUAL[63-8*tx[6:4] -:8];
   end
  end else if(notice_modal && notice_inner(x,y))begin
   if(notice_parameter)begin
    // Three-bar gear icon, active device title, and highlighted current level.
    if(x>=14 && x<=28 && y>=13 && y<=24)
      bitv=(x<=17 && y>=21) || (x>=20 && x<=23 && y>=17) ||
           (x>=26 && y>=13);
    else if(x>=36 && x<100 && y>=10 && y<26)begin
     tx=x-7'd36;gx=tx[3:0];gy=4'(y-10);
     text_line=snapshot.parameter_is_fan ? TEXT_VOICE_26 : TEXT_VOICE_25;
     draw_text=1;selected_glyph=text_line[63-8*tx[6:4] -:8];
    end else if(current_gear==0 && x>=107 && x<=111 && y>=16 && y<=22)
      bitv=home_ref_ascii(4'd0,3'(x-107),3'(y-16));
    else if(x>=13 && x<45 && y>=28)begin
     tx=x-7'd13;gx=tx[3:0];gy=4'(y-28);
     text_line=(snapshot.status==`UI_UNKNOWN || snapshot.status==`UI_UNSUPPORTED) ? 64'hBCAD000000000000 : TEXT_WAIT_NUMBER;
     draw_text=1;selected_glyph=text_line[63-8*tx[6:4] -:8];
    end else if(x>=48 && x<118 && gear_chip_x<=20 && y>=29 && y<=42 &&
                (requested_gear!=3 || !snapshot.parameter_is_fan || FAN_LEVELS==3))begin
     bitv=current_gear==requested_gear || y==29 || y==42 || gear_chip_x==0 || gear_chip_x==20;
     if(gear_chip_x>=8 && gear_chip_x<=12 && y>=32 && y<=38)
      bitv=home_ref_ascii({2'b0,requested_gear},3'(gear_chip_x-8),3'(y-32)) ^
           (current_gear==requested_gear);
    end
   end else begin
    // Monochrome outlined warning icon plus one legible reason.
    if(x>=13 && x<=29 && y>=17 && y<=34)
     bitv=((x==13 || x==29) && y>=20 && y<=31) ||
          ((y==17 || y==34) && x>=16 && x<=26) ||
          ((x==14 || x==28) && (y==19 || y==32)) ||
          ((x>=20 && x<=22) && ((y>=21 && y<=27) || y==30));
    else if(x>=36 && x<116 && y>=18 && y<34)begin
     tx=x-7'd36;gx=tx[3:0];gy=4'(y-18);
     text_line=oled_notice_reason(snapshot);
     draw_text=1;selected_glyph=text_line[63-8*tx[6:4] -:8];
    end
   end
  end else if(oled_manual_home && pixel_status==`UI_MANUAL && !snapshot.manual_badge && x>=32 && x<96 && y>=47 && y<63)begin
   tx=x-7'd32;gy=4'(y-47);gx=tx[3:0];
   draw_text=1;selected_glyph=TEXT_MANUAL[63-8*tx[6:4] -:8];
  end else if(LCD_MODE==2 && pixel_page==C_HOME && oled_inline_status(pixel_status) &&
     (snapshot.busy || pixel_status==`UI_BUSY || pixel_status==`UI_MANUAL ||
      pixel_status==`UI_SCHEDULED || pixel_status==`UI_CANCELLED ||
      (snapshot.voice_awake && snapshot.wake_required)) &&
     x>=71 && x<79 && y>=1 && y<9)begin
    if(pixel_status==`UI_MANUAL)bitv=(x==74 && ((y>=1 && y<=5) || y==7));
    else if(pixel_status==`UI_CANCELLED)bitv=(y>=2 && y<=7 && ((x-71)==(y-1) || (x-71)==(8-y)));
    else bitv=(y==5 || y==6) && ((x==71 && snapshot.motion==0) ||
             (x==73 && snapshot.motion==1) || (x==75 && snapshot.motion==2) || (x==77 && snapshot.motion==3));
  end else if(pixel_page==C_HOME && snapshot.key_page==0 &&
     (LCD_MODE==2 ? oled_inline_status(pixel_status) :
      (!snapshot.busy && (pixel_status==`UI_HOME || pixel_status==`UI_OK))))begin
   bitv=home_reference_pixel(x,y);
   if(ENABLE_NAV && focus_mark[1])bitv=focus_mark[0];
   if(y>=53 && x>=33 && snapshot.last_voice!=0)begin
    native_text=1;tx=x-7'd33;ty=y-6'd53;text_line=last_command;
   end
  end else if(LCD_MODE==2 && pixel_page==C_HOME && snapshot.key_page==1 &&
              oled_inline_status(pixel_status))begin
   if(y>=8 && y<19 && x>=34 && x<94)begin
    native_text=1;tx=x-7'd34;ty=y-6'd8;text_line=OLED_WORD_SYSTEM;
   end else if((y>=24 && y<35)||(y>=37 && y<48)||(y>=50 && y<61))begin
    if(y<35)begin selector_y=24;text_line=OLED_WORD_RECOGNITION;end
    else if(y<48)begin selector_y=37;text_line=OLED_WORD_SPEECH;end
    else begin selector_y=50;text_line=OLED_WORD_BUZZER;end
    ty=y-selector_y;
    if(ENABLE_NAV && x>=6 && x<10 && ty>=3 && ty<=7 &&
       snapshot.nav[1:0]==(selector_y==24 ? 0:selector_y==37 ? 1:2))bitv=(x-6 <= (ty>5 ? 7-ty:ty-3));
    if(x>=14 && x<62)begin native_text=1;tx=x-7'd14;end
    else if(x>=89 && x<118)begin
     // State pills: filled means always-on/enabled. Text keeps its original bitmap.
     inverse=selector_y==24 ? !snapshot.wake_required: selector_y==37 ? snapshot.speech:!snapshot.muted;
     bitv=!inverse && (x==89 || x==117 || ty==0 || ty==10);
     if(x>=92 && x<115)begin
      native_text=1;tx=x-7'd92;
      if(selector_y==24)text_line=snapshot.wake_required ? OLED_WORD_WAKE:OLED_WORD_ALWAYS;
      else if(selector_y==37)text_line=snapshot.speech ? OLED_WORD_ON:OLED_WORD_MUTE;
      else text_line=snapshot.muted ? OLED_WORD_OFF:OLED_WORD_ON;
     end
    end
   end
  end else if(LCD_MODE==2 && pixel_page==C_HOME && snapshot.key_page==2 &&
              oled_inline_status(pixel_status))begin
   // Existing legacy lighting menu still exists; depict its two live lamp channels.
   if(y>=10 && y<21 && x>=40 && x<88)begin
    native_text=1;tx=x-7'd40;ty=y-6'd10;text_line=OLED_WORD_LIGHTING;
   end else if(x>=21 && x<58 && y>=34 && y<52)
    bitv=home_ref_light({1'b0,snapshot.light,snapshot.motion},6'(x-21),5'(y-34));
   else if(x>=70 && x<107 && y>=34 && y<52)
    bitv=home_ref_light({1'b1,snapshot.living,snapshot.motion},6'(x-70),5'(y-34));
  end else if(LCD_MODE==2 && pixel_page==C_HOME && snapshot.key_page==3 &&
       oled_inline_status(pixel_status))begin
   if(y<12)bitv=(x>=79) && home_reference_pixel(x,y);
   else if(y>=51 && x>=48 && x<80)begin
    inverse=x!=48 && x!=79 || (y!=51 && y!=63);
    if(y>=52 && x>=52 && x<75)begin
     native_text=1;tx=x-7'd52;ty=y-6'd51;text_line=current_scene_name;
    end
   end else if(y>=53 && y<60 && x>=6 && x<23)begin
    if(x<11)bitv=home_ref_ascii({1'b0,shown_scene_pick}+4'd1,3'(x-6),3'(y-53));
    else if(x>=12 && x<17)bitv=tiny_pixel(8'd47,3'(x-12),3'(y-53));
    else if(x>=18)bitv=home_ref_ascii(4'd8,3'(x-18),3'(y-53));
   end else bitv=scene_overview_pixel(x,y);
  end else if(LCD_MODE==2 && pixel_page==C_DETAIL && SHOW_SCHEDULE &&
              snapshot.setup_mode!=0 && !snapshot.tune_active && snapshot.review_mode==0)begin
   if(snapshot.setup_mode==1)begin
    if(y<9 && x>=79)bitv=home_reference_pixel(x,y);
    else if(y>=10 && y<20 && x>=6 && x<78)begin
     if(x>=56)begin slot_draw=2;slot_x=x-7'd56;end
     else if(x>=31)begin slot_draw=1;slot_x=x-7'd31;end
     else begin slot_draw=0;slot_x=x-7'd6;end
     if(slot_x<22)begin
      inverse=slot_draw==snapshot.setup_slot;
      bitv=!inverse && (slot_x==0 || slot_x==21 || y==10 || y==19);
      if(y>=11 && y<18)begin
       if(slot_x>=5 && slot_x<10)bitv=tiny_pixel(8'd84,3'(slot_x-5),3'(y-11));
       else if(slot_x>=11 && slot_x<16)bitv=home_ref_ascii(4'd1+{2'b0,slot_draw},3'(slot_x-11),3'(y-11));
      end
     end
    end else if((y>=24 && y<35)||(y>=37 && y<48)||(y>=50 && y<61))begin
     if(y<35)begin selector_y=24;text_line=OLED_WORD_TIMER;end
     else if(y<48)begin selector_y=37;text_line=OLED_WORD_AT_TIME;end
     else begin selector_y=50;text_line=OLED_WORD_SELECT_SCENE;end
     ty=y-selector_y;
     if(ENABLE_NAV && x>=6 && x<10 && ty>=3 && ty<=7 &&
        snapshot.nav[1:0]==(selector_y==24 ? 0:selector_y==37 ? 1:2))bitv=(x-6 <= (ty>5 ? 7-ty:ty-3));
     if(selector_y==50 && snapshot.setup_target>=8 && x>=14 && x<62)
       bitv=home8_named_confirm_pixel(home8_timer_device_index(snapshot.setup_target),6'(x-14),ty[3:0]);
     else if(x>=14 && x<62)begin native_text=1;tx=x-7'd14;end
     else if(x>=83 && x<121)begin
      if(selector_y==24)begin
       inverse=snapshot.setup_enabled;
       bitv=!inverse && (x==83 || x==120 || ty==0 || ty==10);
       if(x>=84 && x<119)begin
        native_text=1;tx=x-7'd84;text_line=snapshot.setup_enabled ? OLED_WORD_ENABLE:OLED_WORD_DISABLE;
       end
      end else if(selector_y==50)begin
       if(snapshot.setup_target>=20)begin
        if(x>=96)begin native_text=1;tx=x-7'd96;text_line=snapshot.setup_target[0] ? OLED_WORD_ON:OLED_WORD_OFF;end
       end else if(snapshot.setup_target>=8)begin
        if(x>=90 && x<95 && ty>=2 && ty<9)
         bitv=home_ref_ascii({2'b0,snapshot.setup_target[1:0]},3'(x-90),3'(ty-2));
        else if(x>=99 && x<111)begin native_text=1;tx=x-7'd99;text_line=64'h7B00000000000000;end
       end else if(x>=96)begin
        native_text=1;tx=x-7'd96;
        case(snapshot.setup_target[2:0])
         0:text_line=OLED_WORD_SC0;1:text_line=OLED_WORD_SC1;2:text_line=OLED_WORD_SC2;3:text_line=OLED_WORD_SC3;
         4:text_line=OLED_WORD_SC4;5:text_line=OLED_WORD_SC5;6:text_line=OLED_WORD_SC6;default:text_line=OLED_WORD_SC7;
        endcase
       end
      end else if(selector_y==37)begin
       tx=x-7'd84;
       if(tx>=24)begin cell_idx=4;tx=tx-7'd24;end
       else if(tx>=18)begin cell_idx=3;tx=tx-7'd18;end
       else if(tx>=12)begin cell_idx=2;tx=tx-7'd12;end
       else if(tx>=6)begin cell_idx=1;tx=tx-7'd6;end
       inverse=((snapshot.setup_field==0 && x>=84 && x<96) ||
               (snapshot.setup_field==1 && x>=102 && x<114));
       if(ty>=2 && ty<9 && x>=84 && x<114)
        bitv=home_ref_ascii(oled_clock_digit(snapshot.setup_time,cell_idx),tx[2:0],3'(ty-2));
      end
     end
    end
   end else begin
    if(y>=10 && y<21 && x>=40 && x<88)begin
     native_text=1;tx=x-7'd40;ty=y-6'd10;text_line=OLED_WORD_CLOCK;
    end else if(snapshot.setup_mode==2)begin
     // Keep the selected field and the time in a separate central region.
     bitv=editor_clock_pixel(x,y);
    end else if(snapshot.setup_mode==3 && y>=35 && y<46 && x>=28 && x<100)begin
     native_text=1;tx=x-7'd28;ty=y-6'd35;
     text_line=snapshot.setup_time[2:0]==0 ? OLED_WORD_CHECKING:
               snapshot.setup_time[2:0]==1 ? OLED_WORD_SAVED:OLED_WORD_FAILED;
    end
   end

  end else if(LCD_MODE==2 && pixel_page==C_DETAIL && SHOW_SCHEDULE &&
              snapshot.seconds_left!=0 && snapshot.setup_mode==0 &&
              !snapshot.tune_active && snapshot.review_mode==0)begin
   // Large countdown, explicit target and ten-second progress bar.
   // Do not interfere with higher-priority confirm/grade/error modals.
   if(y<16)begin
    inverse=1;
    if(x>=32 && x<96)begin draw_text=1;tx=x-7'd32;gx=tx[3:0];gy=y[3:0];selected_glyph=TEXT_TIMER_WARNING[63-8*tx[6:4] -:8];end
    else bitv=0;
   end else if(y>=18 && y<46 && x>=12 && x<32)
    bitv=home_ref_ascii(snapshot.seconds_left==10?4'd1:4'd0,3'((x-7'd12)>>2),3'((y-6'd18)>>2));
   else if(y>=18 && y<46 && x>=36 && x<56)
    bitv=home_ref_ascii(snapshot.seconds_left==10?4'd0:snapshot.seconds_left,3'((x-7'd36)>>2),3'((y-6'd18)>>2));
   else if(y>=30 && y<46 && x>=57 && x<73)begin
    draw_text=1;gx=4'(x-57);gy=4'(y-30);selected_glyph=G_79D2;
   end else if(x==74 && y>=18 && y<48)bitv=1;
   else if(snapshot.scheduled_label_action<8 && y>=19 && y<46 && x>=86 && x<110)begin
    if(y>=19 && y<30)begin native_text=1;tx=x-7'd86;ty=y-6'd19;text_line=64'h5CA2000000000000;end
    else if(y>=34 && y<45)begin
     native_text=1;tx=x-7'd86;ty=y-6'd34;
     case(snapshot.scheduled_label_action[2:0])
      0:text_line=OLED_WORD_SC0;1:text_line=OLED_WORD_SC1;2:text_line=OLED_WORD_SC2;3:text_line=OLED_WORD_SC3;
      4:text_line=OLED_WORD_SC4;5:text_line=OLED_WORD_SC5;6:text_line=OLED_WORD_SC6;default:text_line=OLED_WORD_SC7;
     endcase
    end
   end else if(snapshot.scheduled_label_action>=8 && y>=19 && y<46 && x>=78 && x<126)begin
    if(y>=19 && y<30)
     bitv=home8_named_confirm_pixel(home8_timer_device_index(snapshot.scheduled_label_action),6'(x-78),4'(y-19));
    else if(y>=34 && y<45)begin
     if(snapshot.scheduled_label_action>=20 && x>=90 && x<114)begin
      native_text=1;tx=x-7'd90;ty=y-6'd34;text_line=snapshot.scheduled_label_action[0]?OLED_WORD_ON:OLED_WORD_OFF;
     end else if(snapshot.scheduled_label_action<20)begin
      if(x>=90 && x<95 && y>=36 && y<43)
       bitv=home_ref_ascii({2'b0,snapshot.scheduled_label_action[1:0]},3'(x-90),3'(y-36));
      else if(x>=100 && x<112)begin native_text=1;tx=x-7'd100;ty=y-6'd34;text_line=64'h7B00000000000000;end
     end
    end
   end else if(y>=53 && y<=61 && x>=12 && x<=115)begin
    bitv=(y==53 || y==61 || x==12 || x==115) ||
         ((x-7'd13)<(7'(snapshot.seconds_left)*7'd10) && y>=55 && y<=59);
   end
  end else if(pixel_page==C_DETAIL)begin
   if(clock_area || rpm_area || warning_digits || review_digits || tuning_digits)
    bitv=digit_pixels[7-x[2:0]];
   else begin draw_text=1;selected_glyph=glyph_id;end
   inverse=y<16;
  end else if(pixel_page==C_ERROR)begin
   case(y[5:4])
    0:text_line=TEXT_HEAD;
    1:text_line=snapshot.store_error ? TEXT_JOURNAL_ERROR : message;
    2:if(snapshot.store_error)case(snapshot.store_reason)
      1:text_line=TEXT_READFAIL;2:text_line=TEXT_WRITEFAIL;3:text_line=TEXT_ACKTIME;
      4:text_line=TEXT_VERIFYREAD;5:text_line=TEXT_MISMATCH;default:text_line=TEXT_STORE;
     endcase
     else case(pixel_status)
      `UI_VOICE_FAULT:text_line=TEXT_LINK;`UI_UNKNOWN:text_line=TEXT_RETRY;
      `UI_MANUAL:text_line=TEXT_LOCK;`UI_QUIET:text_line=TEXT_SILENT;
      `UI_BUSY:text_line=TEXT_WAIT;`UI_BAD_LEVEL:text_line=TEXT_LEVEL;
      `UI_NO_ACTION:text_line=TEXT_NOACT;`UI_PARAM_TIMEOUT:text_line=TEXT_TIME;
      default:text_line=TEXT_TACH;
     endcase
    default:text_line=last_command;
   endcase
   draw_text=1;selected_glyph=text_line[63-8*x[6:4] -:8];inverse=y<16;

  end else if(LCD_MODE==2 && pixel_page==C_CONFIRM)begin
   // Monochrome modal: bold header, action pill, compact device rows,
   // inverted numeric chips; retain original key IDs, even with sparse masks.
   candidate_total=confirm_total(snapshot.confirm_mask);
   list_y=candidate_total<=2 ? 6'd31 : candidate_total<=4 ? 6'd24 : candidate_total<=6 ? 6'd19 : 6'd15;
   if(y>=3 && y<14 && x>=5 && x<=122)begin
    bitv=1;
    if(x>=9 && x<57)bitv=!home8_confirm_header_pixel(0,snapshot.confirm_open,6'(x-9),4'(y-3));
    if(x>=89 && x<=120)begin
     bitv=0;
     if(x>=94 && x<118)bitv=home8_confirm_header_pixel(1,snapshot.confirm_open,6'(x-94),4'(y-3));
    end
   end else if(y>=list_y && y<=61 && x>=5 && x<=122)begin
    yd=y-list_y;
    row=yd<12 ? 0 : yd<24 ? 1 : yd<36 ? 2:3;
    ty=yd-(row==0 ? 6'd0 : row==1 ? 6'd12 : row==2 ? 6'd24 : 6'd36);
    if(candidate_total==1)begin
     tx=x>=35 && x<94 ? x-7'd35 : 7'd127;
     candidate_ordinal=row==0 ? 3'd0 : 3'd7;
    end else if(x<64)begin
     tx=x-7'd5;candidate_ordinal={row,1'b0};
    end else begin
     tx=x-7'd64;candidate_ordinal={row,1'b1};
    end
    candidate_slot=confirm_nth(snapshot.confirm_mask,candidate_ordinal);
    if(candidate_slot<7 && tx<58)begin
     if(ty<11 && tx>=1 && tx<=8)begin
      bitv=!((ty==0 || ty==10) && (tx==1 || tx==8));
      if(tx>=2 && tx<7 && ty>=2 && ty<9)
       bitv=!home_ref_ascii(4'd1+{1'b0,candidate_slot},3'(tx-2),3'(ty-2));
     end else if(tx>=10 && tx<58 && ty<11)
      bitv=home8_named_confirm_pixel(candidate_slot,6'(tx-10),ty[3:0]);
     else if(ty==11 && tx>=1 && tx<=56)bitv=1;
    end
   end
  end else if(pixel_page==C_CONFIRM)begin
   if(y<16)begin text_line=TEXT_CONFIRM;draw_text=1;selected_glyph=text_line[63-8*x[6:4] -:8];inverse=1;end
   else begin
    row=y[5:4]-1'b1;dev=c_confirm_dev(row);
    if(dev!=0)begin
     if(x<6 && y[3:0]>=4 && y[3:0]<11)bitv=tiny_pixel(8'd49+{6'd0,row},x[2:0],3'(y[3:0]-4));
     else if(x>=24 && x<56)begin
      text_line=dev==1 ? {G_706F,56'd0} : dev==2 ? {G_98CE,G_6247,48'd0} : {G_63D2,G_5EA7,48'd0};
      draw_text=1;selected_glyph=x<40 ? text_line[63:56] : text_line[55:48];gx=(x-24)&15;
     end else if(x>=88 && x<104)begin draw_text=1;selected_glyph=snapshot.confirm_open ? G_5F00:G_5173;gx=(x-88)&15;end
    end
   end
  end else begin
   bitv=dashboard_pixel(x,y);
   if(y>=16 && snapshot.key_page!=0)begin
    case(y[5:4])
     1:text_line=snapshot.key_page==1 ? TEXT_R1:snapshot.key_page==2 ? TEXT_L1:TEXT_S1;
     2:text_line=snapshot.key_page==1 ? TEXT_R2:snapshot.key_page==2 ? TEXT_L2:TEXT_S2;
     default:text_line=snapshot.key_page==1 ? TEXT_KEYCFG:TEXT_NEXT;
    endcase
    draw_text=1;selected_glyph=text_line[63-8*x[6:4] -:8];
    if(snapshot.key_page==3 && y<48)
     inverse=snapshot.scene==({1'b0,y[5:4]-2'd1,2'b0}+{1'b0,x[6:5]});
   end else if(y>=48)begin
    text_line=pixel_status==`UI_WAIT_NUMBER ? TEXT_WAIT_NUMBER:last_command;
    draw_text=1;selected_glyph=text_line[63-8*x[6:4] -:8];gy=y[3:0];
   end
  end
  // A single glyph lookup after coordinate/layout selection keeps resources bounded.
  if(draw_text)bitv=c_glyph_pixel(selected_glyph,{3'd0,gx},{2'd0,gy});

  if(native_text)begin
   // Eight complete 11x11 cells fit in the footer; one gap column, no dynamic scaling.
   if(tx>=84)begin cell_idx=7;tx=tx-7'd84;end
   else if(tx>=72)begin cell_idx=6;tx=tx-7'd72;end
   else if(tx>=60)begin cell_idx=5;tx=tx-7'd60;end
   else if(tx>=48)begin cell_idx=4;tx=tx-7'd48;end
   else if(tx>=36)begin cell_idx=3;tx=tx-7'd36;end
   else if(tx>=24)begin cell_idx=2;tx=tx-7'd24;end
   else if(tx>=12)begin cell_idx=1;tx=tx-7'd12;end
   else cell_idx=0;
   selected_glyph=text_line[63-8*cell_idx -:8];
   bitv=tx<11 && ty<11 && oled_native_text(selected_glyph,tx[3:0],ty[3:0]);
  end
  c_pixel=inverse ? !bitv:bitv;
 end
endfunction

