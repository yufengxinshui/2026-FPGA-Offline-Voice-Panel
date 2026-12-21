// Date fields use packed BCD YY-MM-DD and Sunday=0 through Saturday=6.
function automatic [7:0] calendar_dec(input [7:0] x);
 calendar_dec=8'(x[7:4])*8'd10+8'(x[3:0]);
endfunction
function automatic [7:0] calendar_bcd(input [7:0] x);
 calendar_bcd={4'(x/8'd10),4'(x%8'd10)};
endfunction
function automatic [7:0] calendar_month_days(input [7:0] yy,mm);
 begin
  case(mm)
   8'h02: calendar_month_days=(calendar_dec(yy) & 8'h03)==0 ? 8'h29 : 8'h28;
   8'h04,8'h06,8'h09,8'h11: calendar_month_days=8'h30;
   default: calendar_month_days=8'h31;
  endcase
 end
endfunction
function automatic calendar_valid_ymd(input [7:0] yy,mm,dd);
 calendar_valid_ymd=yy[7:4]<=9 && yy[3:0]<=9 && mm>=1 && mm<=8'h12 &&
                     mm[3:0]<=9 && dd>=1 && dd[3:0]<=9 && dd<=calendar_month_days(yy,mm);
endfunction
function automatic date_weekday_valid(input [31:0] dt);
 date_weekday_valid=calendar_valid_ymd(dt[31:24],dt[23:16],dt[15:8]) && dt[7:0]<=6;
endfunction
function automatic [7:0] calendar_inc(input [7:0] x);
 calendar_inc=x+(x[3:0]==9 ? 8'd7 : 8'd1);
endfunction
function automatic [31:0] calendar_next(input [31:0] dt);
 logic [7:0] y,m,d,w;
 begin
  {y,m,d,w}=dt;
  w=w==6 ? 8'd0 : w+1'b1;
  if(d!=calendar_month_days(y,m))d=calendar_inc(d);
  else begin
   d=1;
   if(m!=8'h12)m=calendar_inc(m);
   else begin m=1;y=calendar_inc(y);end
  end
  calendar_next={y,m,d,w};
 end
endfunction
