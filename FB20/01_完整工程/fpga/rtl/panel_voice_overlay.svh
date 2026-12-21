function automatic bit voice_glyph(input [3:0] glyph,input [3:0] gx,gy);
reg [10:0] bits; begin bits=0;
case ({glyph,gy})
8'h00:bits=11'h020;
8'h01:bits=11'h020;
8'h02:bits=11'h12c;
8'h03:bits=11'h124;
8'h04:bits=11'h326;
8'h05:bits=11'h222;
8'h06:bits=11'h623;
8'h07:bits=11'h020;
8'h08:bits=11'h020;
8'h09:bits=11'h0e0;
8'h10:bits=11'h3de;
8'h11:bits=11'h092;
8'h12:bits=11'h7f2;
8'h13:bits=11'h19e;
8'h14:bits=11'h340;
8'h15:bits=11'h7fc;
8'h16:bits=11'h104;
8'h17:bits=11'h1fc;
8'h18:bits=11'h104;
8'h19:bits=11'h1fc;
8'h20:bits=11'h7c8;
8'h21:bits=11'h29c;
8'h22:bits=11'h3a6;
8'h23:bits=11'h2c9;
8'h24:bits=11'h388;
8'h25:bits=11'h2be;
8'h26:bits=11'h286;
8'h27:bits=11'h3dc;
8'h28:bits=11'h788;
8'h29:bits=11'h084;
8'h30:bits=11'h00e;
8'h31:bits=11'h3b8;
8'h32:bits=11'h2a0;
8'h33:bits=11'h2a0;
8'h34:bits=11'h2bf;
8'h35:bits=11'h2a4;
8'h36:bits=11'h2a4;
8'h37:bits=11'h3a4;
8'h38:bits=11'h264;
8'h39:bits=11'h044;
8'h40:bits=11'h020;
8'h41:bits=11'h020;
8'h42:bits=11'h3fe;
8'h43:bits=11'h222;
8'h44:bits=11'h222;
8'h45:bits=11'h3fe;
8'h46:bits=11'h020;
8'h47:bits=11'h020;
8'h48:bits=11'h020;
8'h49:bits=11'h020;
8'h50:bits=11'h37e;
8'h51:bits=11'h142;
8'h52:bits=11'h042;
8'h53:bits=11'h642;
8'h54:bits=11'h242;
8'h55:bits=11'h27e;
8'h56:bits=11'h200;
8'h57:bits=11'h380;
8'h58:bits=11'h3e6;
8'h59:bits=11'h2c3;
8'h60:bits=11'h3e2;
8'h61:bits=11'h22a;
8'h62:bits=11'h22a;
8'h63:bits=11'h3ea;
8'h64:bits=11'h10a;
8'h65:bits=11'h7ea;
8'h66:bits=11'h12a;
8'h67:bits=11'h12a;
8'h68:bits=11'h222;
8'h69:bits=11'h4ce;
8'h70:bits=11'h3ff;
8'h71:bits=11'h110;
8'h72:bits=11'h07e;
8'h73:bits=11'h610;
8'h74:bits=11'h2ff;
8'h75:bits=11'h242;
8'h76:bits=11'h242;
8'h77:bits=11'h27e;
8'h78:bits=11'h3fe;
8'h79:bits=11'h342;
8'h7a:bits=11'h04e;
8'h80:bits=11'h244;
8'h81:bits=11'h12c;
8'h82:bits=11'h07e;
8'h83:bits=11'h642;
8'h84:bits=11'h27e;
8'h85:bits=11'h228;
8'h86:bits=11'h228;
8'h87:bits=11'h2a9;
8'h88:bits=11'h3c9;
8'h89:bits=11'h28f;
8'h90:bits=11'h20e;
8'h91:bits=11'h278;
8'h92:bits=11'h118;
8'h93:bits=11'h0ff;
8'h94:bits=11'h618;
8'h95:bits=11'h27e;
8'h96:bits=11'h242;
8'h97:bits=11'h242;
8'h98:bits=11'h3fe;
8'h99:bits=11'h342;
default: bits=0;
endcase
voice_glyph=gx<11 && bits[10-gx];
end endfunction

// {inside popup, ink}; outside the popup the FPGA preserves and softens
// the current frame from the original renderer using the raster pipeline.
function automatic [1:0] voice_overlay_pixel(input [6:0] x,input [5:0] y,input [1:0] phase,motion);
 reg ink; reg [6:0] tx; reg [5:0] envelope; reg [3:0] gly;
 reg [3:0] pos; reg [5:0] wave;
 begin
 ink=0;tx=0;envelope=0;gly=0;pos=0;wave=0;
 voice_overlay_pixel=0;
 if(phase!=0 && x>=3 && x<=124 && y>=6 && y<=57)begin
  if(x==3 || x==124)ink=y>=8 && y<=55;
  else if(y==6 || y==57)ink=x>=5 && x<=122;
  else if((x==4 || x==123) && (y==7 || y==56))ink=1;
  else if(x>=12 && x<=33 && y>=12 && y<=27)begin
   ink=((x==12 || x==33) && y>12 && y<27) || ((y==12 || y==27) && x>12 && x<33);
   if((x==17 || x==18 || x==27 || x==28) && y>=17 && y<=(motion==3 ? 17:19))ink=1;
   if(x>=20 && x<=24 && y==23)ink=1;
  end else if(x>=38 && x<98 && y>=13 && y<24)begin
   tx=x-38;
   if(tx>=48)begin gly=4;tx=tx-48;end
   else if(tx>=36)begin gly=phase==1 ? 3:6;tx=tx-36;end
   else if(tx>=24)begin gly=phase==1 ? 2:5;tx=tx-24;end
   else if(tx>=12)begin gly=1;tx=tx-12;end
   ink=tx<11 && voice_glyph(gly,tx[3:0],4'(y-13));
  end else if(x>=102 && x<=114 && y==22)ink=(x[1:0]==2);
  else if(x>=12 && x<=116 && y>=29 && y<=42)begin
   pos=x[3:0]+{motion,2'b00};
   envelope=(x<27 || x>101) ? 2:((x<44 || x>84) ? 4:6);
   wave=pos[3] ? 6'd36-((envelope * {3'd0,pos[2:0]})>>3) :
               6'd36+((envelope * {3'd0,pos[2:0]})>>3);
   ink=y==wave || (y==36 && x[2:0]==0);
  end else if(phase==1 && x>=46 && x<82 && y>=45 && y<56)begin
   tx=x-46;
   if(tx>=24)begin gly=9;tx=tx-24;end
   else if(tx>=12)begin gly=8;tx=tx-12;end
   else gly=7;
   ink=tx<11 && voice_glyph(gly,tx[3:0],4'(y-45));
  end
  voice_overlay_pixel={1'b1,ink};
 end
 end
endfunction
