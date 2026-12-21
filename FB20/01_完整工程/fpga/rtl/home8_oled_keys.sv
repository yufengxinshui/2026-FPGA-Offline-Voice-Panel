
module home8_oled_keys #(parameter integer FAN_LEVELS=3, IDLE_MS=10000, parameter ENABLE_SCHEDULE=1) (
 input wire voice_timer_select, input wire [1:0] voice_timer_target,
 input wire clk,rst,tick_ms, ready, busy, review_mode, confirm_pending, voice_activity,
 input wire key_valid, key_repeat,
 input wire [5:0] key_cmd,
 input wire [1:0] setup_mode, light_level,living_level,fan_level,
 input wire [2:0] scene,
 input wire [6:0] confirm_mask,
 input wire [3:0] room_relays,
 output wire [1:0] oled_page,
 output wire [2:0] cursor, preview_scene,
 output logic nav_valid,editor_valid,editor_enter,
 output reg navigation_beep,
 output logic [5:0] nav_cmd,editor_cmd
);
 localparam [3:0] K1=0,K2=1,K3=2,KA=3,K4=4,K5=5,K6=6,KB=7,K7=8,K8=9,K9=10,KC=11,KS=12,K0=13,KH=14,KD=15;
 localparam [1:0] HOME=0, SYSTEM=1, SCENES=3;
 // Decode the existing matrix row/column command table; pins and scan polarity do not change.
 reg [3:0] k;
 always @* case(key_cmd)
  4:k=K1;5:k=K2;8:k=K3;9:k=KA;
  20:k=K4;3:k=K5;7:k=K6;11:k=KB;
  13:k=K7;12:k=K8;14:k=K9;17:k=KC;
  2:k=KS;6:k=K0;10:k=KH;default:k=KD;
 endcase
 reg [1:0] page;
 reg [2:0] home_cursor, edit_scene;
 reg [1:0] system_row,timer_row;
 reg [$clog2(IDLE_MS+1)-1:0] idle;
 assign oled_page=page;
 assign preview_scene=edit_scene;
 assign cursor=setup_mode==1 ? {1'b0,timer_row}:page==SYSTEM ? {1'b0,system_row}:home_cursor;
 function automatic [5:0] scene_cmd(input [2:0] id);
  case(id) 0:scene_cmd=13;1:scene_cmd=12;2:scene_cmd=14;default:scene_cmd=6'd49+id;endcase
 endfunction
 function automatic [5:0] cycle_l(input [1:0] lev,input bit living);
  if(living)cycle_l=lev==3 ? 6'd46:6'd47+lev;
  else cycle_l=lev==3 ? 6'd42:6'd43+lev;
 endfunction
 // Only on HOME: 9 steps down the focused lamp. 1/3 and 5/# still cycle;
 // in the timer/clock editors 9 remains Save. Never wrap OFF back to full.
 function automatic [5:0] dim_l(input [1:0] lev,input bit living);
  case(lev)
   3:dim_l=living ? 6'd48:6'd44;
   2:dim_l=living ? 6'd47:6'd43;
   1:dim_l=living ? 6'd46:6'd42;
   default:dim_l=0;
  endcase
 endfunction
 wire [5:0] cycle_f=fan_level>=FAN_LEVELS ? 6'd7:6'd31+fan_level;
 wire accept_repeat=key_repeat &&
  ((setup_mode==0 && page==SCENES && (k==K4 || k==K6)) ||
   (setup_mode==1 && timer_row==1 && (k==K4 || k==K6)) ||
   (setup_mode==2 && (k==K2 || k==K8)));
 always @* begin
  nav_valid=0;nav_cmd=0;editor_valid=0;editor_cmd=0;editor_enter=0;
  if (review_mode) begin editor_valid=key_valid;editor_cmd=key_cmd; end
  else if (ready && (key_valid || accept_repeat)) begin
   if(confirm_pending) begin
    if(key_valid) case(k)
     KS:nav_cmd=16;
     K1:if(confirm_mask[0])nav_cmd=42;
     K2:if(confirm_mask[1])nav_cmd=46;
     K3:if(confirm_mask[2])nav_cmd=7;
     K4:if(confirm_mask[3])nav_cmd=35;
     K5:if(confirm_mask[4])nav_cmd=37;
     K6:if(confirm_mask[5])nav_cmd=39;
     K7:if(confirm_mask[6])nav_cmd=41;
     KH:if(|confirm_mask && ((confirm_mask & (confirm_mask-7'd1))==0))nav_cmd=22;
     default:;
    endcase
   end else if(setup_mode!=0) begin
    if(k==KS)editor_cmd=16;
    else if(k==KA && key_valid)editor_cmd=16;
    else if(setup_mode==1) case(k)
     K4:case(timer_row) 0:editor_cmd=20;1:editor_cmd=9;2:editor_cmd=58;default:;endcase
     K6:case(timer_row) 0:editor_cmd=3;1:editor_cmd=8;2:editor_cmd=59;default:;endcase
     K5,KH:case(timer_row) 0:editor_cmd=7;1:editor_cmd=5;2:editor_cmd=59;default:;endcase
     K9:editor_cmd=14;
     default:;
    endcase
    else if(setup_mode==2) case(k)
     K4:editor_cmd=4;K6:editor_cmd=5;K2:editor_cmd=8;K8:editor_cmd=9;K5,K9,KH:editor_cmd=14;default:;
    endcase
    else if(setup_mode==3 && key_valid) editor_cmd=16;
   end else if(key_valid && k==KA) begin
    if(ENABLE_SCHEDULE && page==SCENES)editor_enter=1;
    if(ENABLE_SCHEDULE && page==SYSTEM)editor_cmd=12;
   end else if(key_valid && !busy && k==KB)nav_cmd=57;
   else if(key_valid && !busy && k==KC)nav_cmd=60;
   else if(key_valid && !busy && k==KD)nav_cmd=scene_cmd(scene+3'd1);
   else if(key_valid && !busy && k==K1)nav_cmd=cycle_l(light_level,0);
   else if(key_valid && !busy && k==K3)nav_cmd=cycle_l(living_level,1);
   else if(key_valid && !busy && k==K7)nav_cmd=cycle_f;
   else if(key_valid && !busy && page==HOME && k==K9)case(home_cursor)
    1:nav_cmd=dim_l(light_level,0);
    2:nav_cmd=dim_l(living_level,1);
    default:;
   endcase
   else if(key_valid && !busy && k==K0)nav_cmd=(|room_relays || light_level!=0 || living_level!=0 || fan_level!=0) ? 51:50;
   else if(key_valid && !busy && page==SCENES && (k==K5 || k==KH)) nav_cmd=scene_cmd(edit_scene);
   else if(key_valid && !busy && page==SYSTEM && (k==K4 || k==K6 || k==K5 || k==KH))
      case(system_row) 0:nav_cmd=57;1:nav_cmd=60;2:nav_cmd=17;default:;endcase
   else if(key_valid && !busy && page==HOME && (k==K5 || k==KH)) case(home_cursor)
    0:nav_cmd=cycle_f;1:nav_cmd=cycle_l(light_level,0);2:nav_cmd=cycle_l(living_level,1);
    3:nav_cmd=room_relays[0]?35:34;4:nav_cmd=room_relays[3]?41:40;
    5:nav_cmd=room_relays[1]?37:36;6:nav_cmd=room_relays[2]?39:38;default:;
   endcase
   editor_valid=editor_cmd!=0;
   nav_valid=nav_cmd!=0;
  end
 end
 // A navigation key has no core command to acknowledge. Compare the accepted
 // state transition instead of the raw key: no sound at cursor limits, on
 // ignored input, on held repeats or during automatic page changes.
 wire [9:0] navigation_state={page,home_cursor,edit_scene,system_row};
 reg [9:0] navigation_before;
 reg navigation_check;
 always @(posedge clk)begin
  if(rst)begin navigation_before<=0;navigation_check<=0;navigation_beep<=0;end
  else begin
   navigation_before<=navigation_state;
   navigation_check<=ready && !review_mode && !confirm_pending && key_valid &&
                     setup_mode==0 && !nav_valid;
   navigation_beep<=navigation_check && navigation_before!=navigation_state;
  end
 end
 always @(posedge clk) begin
  if(rst)begin page<=HOME;home_cursor<=0;edit_scene<=0;system_row<=0;timer_row<=0;idle<=0;end
  else if(ready && !review_mode)begin
   if(key_valid || accept_repeat || voice_activity)idle<=IDLE_MS;
   else if(tick_ms && idle!=0)idle<=idle-1'b1;
   if(tick_ms && idle==1 && !(key_valid || accept_repeat || voice_activity))page<=HOME;
   if(voice_timer_select && !confirm_pending)timer_row<=voice_timer_target;
   else if(!confirm_pending && (key_valid || accept_repeat))begin
    if(k==KS)page<=HOME;
    else if(k==KA && key_valid)case(setup_mode)
     1:begin page<=SYSTEM;system_row<=0;end
     2,3:page<=HOME;
     default:case(page)
      HOME:begin page<=SCENES;edit_scene<=scene;end
      SCENES:begin page<=ENABLE_SCHEDULE ? HOME:SYSTEM;timer_row<=0;end
      default:page<=HOME;
     endcase
    endcase
    else if(setup_mode==1 && key_valid)case(k)
     K2:timer_row<=timer_row==0?2:timer_row-1'b1;
     K8:timer_row<=timer_row==2?0:timer_row+1'b1;
     default:;
    endcase
    else if(setup_mode==0)case(page)
     HOME:case(k)
      K4:case(home_cursor) 1,2:home_cursor<=0;3,4:home_cursor<=1;5,6:home_cursor<=2;default:;endcase
      K6:case(home_cursor) 0:home_cursor<=1;1:home_cursor<=3;2:home_cursor<=5;3:home_cursor<=4;5:home_cursor<=6;default:;endcase
      K2:case(home_cursor) 2:home_cursor<=1;5:home_cursor<=3;6:home_cursor<=4;default:;endcase
      K8:case(home_cursor) 0:home_cursor<=2;1:home_cursor<=2;3:home_cursor<=5;4:home_cursor<=6;default:;endcase
      default:;
     endcase
     SCENES:case(k)
      K2,K4:edit_scene<=edit_scene-3'd1;
      K6,K8:edit_scene<=edit_scene+3'd1;
      K5,KH:if(!busy)page<=HOME;
      default:;
     endcase
     default:case(k)
      K2:system_row<=system_row==0?2:system_row-1'b1;
      K8:system_row<=system_row==2?0:system_row+1'b1;
      default:;
     endcase
    endcase
   end
  end
 end
endmodule
