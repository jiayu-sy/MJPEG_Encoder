module HeaderRam(d, waddr, raddr, we, clk, q);
output [7:0] q;
input [7:0] d;
input[9:0] raddr;
input[9:0] waddr;
input clk, we;

reg [9:0] read_addr;
reg[7:0] mem [1023:0] /* synthesis syn_ramstyle="block_ram" */;

// JPEG header data inlined from header.hex (623 bytes).
// Eliminates $readmemh file-path issues with Vivado synthesis.
initial begin
    mem[0]=8'hFF; mem[1]=8'hD8; mem[2]=8'hFF; mem[3]=8'hE0; mem[4]=8'h00; mem[5]=8'h10; mem[6]=8'h4A; mem[7]=8'h46;
    mem[8]=8'h49; mem[9]=8'h46; mem[10]=8'h00; mem[11]=8'h01; mem[12]=8'h01; mem[13]=8'h00; mem[14]=8'h00; mem[15]=8'h01;
    mem[16]=8'h00; mem[17]=8'h01; mem[18]=8'h00; mem[19]=8'h00; mem[20]=8'hFF; mem[21]=8'hC0; mem[22]=8'h00; mem[23]=8'h11;
    mem[24]=8'h08; mem[25]=8'h01; mem[26]=8'h20; mem[27]=8'h01; mem[28]=8'h60; mem[29]=8'h03; mem[30]=8'h01; mem[31]=8'h21;
    mem[32]=8'h00; mem[33]=8'h02; mem[34]=8'h11; mem[35]=8'h01; mem[36]=8'h03; mem[37]=8'h11; mem[38]=8'h01; mem[39]=8'hFF;
    mem[40]=8'hDB; mem[41]=8'h00; mem[42]=8'h43; mem[43]=8'h00; mem[44]=8'h01; mem[45]=8'h01; mem[46]=8'h01; mem[47]=8'h01;
    mem[48]=8'h01; mem[49]=8'h01; mem[50]=8'h01; mem[51]=8'h01; mem[52]=8'h01; mem[53]=8'h01; mem[54]=8'h01; mem[55]=8'h01;
    mem[56]=8'h01; mem[57]=8'h01; mem[58]=8'h01; mem[59]=8'h01; mem[60]=8'h01; mem[61]=8'h01; mem[62]=8'h01; mem[63]=8'h01;
    mem[64]=8'h01; mem[65]=8'h01; mem[66]=8'h01; mem[67]=8'h01; mem[68]=8'h01; mem[69]=8'h01; mem[70]=8'h01; mem[71]=8'h01;
    mem[72]=8'h01; mem[73]=8'h01; mem[74]=8'h01; mem[75]=8'h01; mem[76]=8'h01; mem[77]=8'h01; mem[78]=8'h01; mem[79]=8'h01;
    mem[80]=8'h01; mem[81]=8'h01; mem[82]=8'h01; mem[83]=8'h01; mem[84]=8'h01; mem[85]=8'h01; mem[86]=8'h01; mem[87]=8'h01;
    mem[88]=8'h01; mem[89]=8'h01; mem[90]=8'h01; mem[91]=8'h01; mem[92]=8'h01; mem[93]=8'h01; mem[94]=8'h01; mem[95]=8'h01;
    mem[96]=8'h01; mem[97]=8'h01; mem[98]=8'h01; mem[99]=8'h01; mem[100]=8'h01; mem[101]=8'h01; mem[102]=8'h01; mem[103]=8'h01;
    mem[104]=8'h01; mem[105]=8'h01; mem[106]=8'h01; mem[107]=8'h01; mem[108]=8'hFF; mem[109]=8'hDB; mem[110]=8'h00; mem[111]=8'h43;
    mem[112]=8'h01; mem[113]=8'h01; mem[114]=8'h01; mem[115]=8'h01; mem[116]=8'h01; mem[117]=8'h01; mem[118]=8'h01; mem[119]=8'h01;
    mem[120]=8'h01; mem[121]=8'h01; mem[122]=8'h01; mem[123]=8'h01; mem[124]=8'h01; mem[125]=8'h01; mem[126]=8'h01; mem[127]=8'h01;
    mem[128]=8'h01; mem[129]=8'h01; mem[130]=8'h01; mem[131]=8'h01; mem[132]=8'h01; mem[133]=8'h01; mem[134]=8'h01; mem[135]=8'h01;
    mem[136]=8'h01; mem[137]=8'h01; mem[138]=8'h01; mem[139]=8'h01; mem[140]=8'h01; mem[141]=8'h01; mem[142]=8'h01; mem[143]=8'h01;
    mem[144]=8'h01; mem[145]=8'h01; mem[146]=8'h01; mem[147]=8'h01; mem[148]=8'h01; mem[149]=8'h01; mem[150]=8'h01; mem[151]=8'h01;
    mem[152]=8'h01; mem[153]=8'h01; mem[154]=8'h01; mem[155]=8'h01; mem[156]=8'h01; mem[157]=8'h01; mem[158]=8'h01; mem[159]=8'h01;
    mem[160]=8'h01; mem[161]=8'h01; mem[162]=8'h01; mem[163]=8'h01; mem[164]=8'h01; mem[165]=8'h01; mem[166]=8'h01; mem[167]=8'h01;
    mem[168]=8'h01; mem[169]=8'h01; mem[170]=8'h01; mem[171]=8'h01; mem[172]=8'h01; mem[173]=8'h01; mem[174]=8'h01; mem[175]=8'h01;
    mem[176]=8'h01; mem[177]=8'hFF; mem[178]=8'hC4; mem[179]=8'h00; mem[180]=8'h1F; mem[181]=8'h00; mem[182]=8'h00; mem[183]=8'h01;
    mem[184]=8'h05; mem[185]=8'h01; mem[186]=8'h01; mem[187]=8'h01; mem[188]=8'h01; mem[189]=8'h01; mem[190]=8'h01; mem[191]=8'h00;
    mem[192]=8'h00; mem[193]=8'h00; mem[194]=8'h00; mem[195]=8'h00; mem[196]=8'h00; mem[197]=8'h00; mem[198]=8'h00; mem[199]=8'h01;
    mem[200]=8'h02; mem[201]=8'h03; mem[202]=8'h04; mem[203]=8'h05; mem[204]=8'h06; mem[205]=8'h07; mem[206]=8'h08; mem[207]=8'h09;
    mem[208]=8'h0A; mem[209]=8'h0B; mem[210]=8'hFF; mem[211]=8'hC4; mem[212]=8'h00; mem[213]=8'h1F; mem[214]=8'h01; mem[215]=8'h00;
    mem[216]=8'h03; mem[217]=8'h01; mem[218]=8'h01; mem[219]=8'h01; mem[220]=8'h01; mem[221]=8'h01; mem[222]=8'h01; mem[223]=8'h01;
    mem[224]=8'h01; mem[225]=8'h01; mem[226]=8'h00; mem[227]=8'h00; mem[228]=8'h00; mem[229]=8'h00; mem[230]=8'h00; mem[231]=8'h00;
    mem[232]=8'h01; mem[233]=8'h02; mem[234]=8'h03; mem[235]=8'h04; mem[236]=8'h05; mem[237]=8'h06; mem[238]=8'h07; mem[239]=8'h08;
    mem[240]=8'h09; mem[241]=8'h0A; mem[242]=8'h0B; mem[243]=8'hFF; mem[244]=8'hC4; mem[245]=8'h00; mem[246]=8'hB5; mem[247]=8'h10;
    mem[248]=8'h00; mem[249]=8'h02; mem[250]=8'h01; mem[251]=8'h03; mem[252]=8'h03; mem[253]=8'h02; mem[254]=8'h04; mem[255]=8'h03;
    mem[256]=8'h05; mem[257]=8'h05; mem[258]=8'h04; mem[259]=8'h04; mem[260]=8'h00; mem[261]=8'h00; mem[262]=8'h01; mem[263]=8'h7D;
    mem[264]=8'h01; mem[265]=8'h02; mem[266]=8'h03; mem[267]=8'h00; mem[268]=8'h04; mem[269]=8'h11; mem[270]=8'h05; mem[271]=8'h12;
    mem[272]=8'h21; mem[273]=8'h31; mem[274]=8'h41; mem[275]=8'h06; mem[276]=8'h13; mem[277]=8'h51; mem[278]=8'h61; mem[279]=8'h07;
    mem[280]=8'h22; mem[281]=8'h71; mem[282]=8'h14; mem[283]=8'h32; mem[284]=8'h81; mem[285]=8'h91; mem[286]=8'hA1; mem[287]=8'h08;
    mem[288]=8'h23; mem[289]=8'h42; mem[290]=8'hB1; mem[291]=8'hC1; mem[292]=8'h15; mem[293]=8'h52; mem[294]=8'hD1; mem[295]=8'hF0;
    mem[296]=8'h24; mem[297]=8'h33; mem[298]=8'h62; mem[299]=8'h72; mem[300]=8'h82; mem[301]=8'h09; mem[302]=8'h0A; mem[303]=8'h16;
    mem[304]=8'h17; mem[305]=8'h18; mem[306]=8'h19; mem[307]=8'h1A; mem[308]=8'h25; mem[309]=8'h26; mem[310]=8'h27; mem[311]=8'h28;
    mem[312]=8'h29; mem[313]=8'h2A; mem[314]=8'h34; mem[315]=8'h35; mem[316]=8'h36; mem[317]=8'h37; mem[318]=8'h38; mem[319]=8'h39;
    mem[320]=8'h3A; mem[321]=8'h43; mem[322]=8'h44; mem[323]=8'h45; mem[324]=8'h46; mem[325]=8'h47; mem[326]=8'h48; mem[327]=8'h49;
    mem[328]=8'h4A; mem[329]=8'h53; mem[330]=8'h54; mem[331]=8'h55; mem[332]=8'h56; mem[333]=8'h57; mem[334]=8'h58; mem[335]=8'h59;
    mem[336]=8'h5A; mem[337]=8'h63; mem[338]=8'h64; mem[339]=8'h65; mem[340]=8'h66; mem[341]=8'h67; mem[342]=8'h68; mem[343]=8'h69;
    mem[344]=8'h6A; mem[345]=8'h73; mem[346]=8'h74; mem[347]=8'h75; mem[348]=8'h76; mem[349]=8'h77; mem[350]=8'h78; mem[351]=8'h79;
    mem[352]=8'h7A; mem[353]=8'h83; mem[354]=8'h84; mem[355]=8'h85; mem[356]=8'h86; mem[357]=8'h87; mem[358]=8'h88; mem[359]=8'h89;
    mem[360]=8'h8A; mem[361]=8'h92; mem[362]=8'h93; mem[363]=8'h94; mem[364]=8'h95; mem[365]=8'h96; mem[366]=8'h97; mem[367]=8'h98;
    mem[368]=8'h99; mem[369]=8'h9A; mem[370]=8'hA2; mem[371]=8'hA3; mem[372]=8'hA4; mem[373]=8'hA5; mem[374]=8'hA6; mem[375]=8'hA7;
    mem[376]=8'hA8; mem[377]=8'hA9; mem[378]=8'hAA; mem[379]=8'hB2; mem[380]=8'hB3; mem[381]=8'hB4; mem[382]=8'hB5; mem[383]=8'hB6;
    mem[384]=8'hB7; mem[385]=8'hB8; mem[386]=8'hB9; mem[387]=8'hBA; mem[388]=8'hC2; mem[389]=8'hC3; mem[390]=8'hC4; mem[391]=8'hC5;
    mem[392]=8'hC6; mem[393]=8'hC7; mem[394]=8'hC8; mem[395]=8'hC9; mem[396]=8'hCA; mem[397]=8'hD2; mem[398]=8'hD3; mem[399]=8'hD4;
    mem[400]=8'hD5; mem[401]=8'hD6; mem[402]=8'hD7; mem[403]=8'hD8; mem[404]=8'hD9; mem[405]=8'hDA; mem[406]=8'hE1; mem[407]=8'hE2;
    mem[408]=8'hE3; mem[409]=8'hE4; mem[410]=8'hE5; mem[411]=8'hE6; mem[412]=8'hE7; mem[413]=8'hE8; mem[414]=8'hE9; mem[415]=8'hEA;
    mem[416]=8'hF1; mem[417]=8'hF2; mem[418]=8'hF3; mem[419]=8'hF4; mem[420]=8'hF5; mem[421]=8'hF6; mem[422]=8'hF7; mem[423]=8'hF8;
    mem[424]=8'hF9; mem[425]=8'hFA; mem[426]=8'hFF; mem[427]=8'hC4; mem[428]=8'h00; mem[429]=8'hB5; mem[430]=8'h11; mem[431]=8'h00;
    mem[432]=8'h02; mem[433]=8'h01; mem[434]=8'h02; mem[435]=8'h04; mem[436]=8'h04; mem[437]=8'h03; mem[438]=8'h04; mem[439]=8'h07;
    mem[440]=8'h05; mem[441]=8'h04; mem[442]=8'h04; mem[443]=8'h00; mem[444]=8'h01; mem[445]=8'h02; mem[446]=8'h77; mem[447]=8'h00;
    mem[448]=8'h01; mem[449]=8'h02; mem[450]=8'h03; mem[451]=8'h11; mem[452]=8'h04; mem[453]=8'h05; mem[454]=8'h21; mem[455]=8'h31;
    mem[456]=8'h06; mem[457]=8'h12; mem[458]=8'h41; mem[459]=8'h51; mem[460]=8'h07; mem[461]=8'h61; mem[462]=8'h71; mem[463]=8'h13;
    mem[464]=8'h22; mem[465]=8'h32; mem[466]=8'h81; mem[467]=8'h08; mem[468]=8'h14; mem[469]=8'h42; mem[470]=8'h91; mem[471]=8'hA1;
    mem[472]=8'hB1; mem[473]=8'hC1; mem[474]=8'h09; mem[475]=8'h23; mem[476]=8'h33; mem[477]=8'h52; mem[478]=8'hF0; mem[479]=8'h15;
    mem[480]=8'h62; mem[481]=8'h72; mem[482]=8'hD1; mem[483]=8'h0A; mem[484]=8'h16; mem[485]=8'h24; mem[486]=8'h34; mem[487]=8'hE1;
    mem[488]=8'h25; mem[489]=8'hF1; mem[490]=8'h17; mem[491]=8'h18; mem[492]=8'h19; mem[493]=8'h1A; mem[494]=8'h26; mem[495]=8'h27;
    mem[496]=8'h28; mem[497]=8'h29; mem[498]=8'h2A; mem[499]=8'h35; mem[500]=8'h36; mem[501]=8'h37; mem[502]=8'h38; mem[503]=8'h39;
    mem[504]=8'h3A; mem[505]=8'h43; mem[506]=8'h44; mem[507]=8'h45; mem[508]=8'h46; mem[509]=8'h47; mem[510]=8'h48; mem[511]=8'h49;
    mem[512]=8'h4A; mem[513]=8'h53; mem[514]=8'h54; mem[515]=8'h55; mem[516]=8'h56; mem[517]=8'h57; mem[518]=8'h58; mem[519]=8'h59;
    mem[520]=8'h5A; mem[521]=8'h63; mem[522]=8'h64; mem[523]=8'h65; mem[524]=8'h66; mem[525]=8'h67; mem[526]=8'h68; mem[527]=8'h69;
    mem[528]=8'h6A; mem[529]=8'h73; mem[530]=8'h74; mem[531]=8'h75; mem[532]=8'h76; mem[533]=8'h77; mem[534]=8'h78; mem[535]=8'h79;
    mem[536]=8'h7A; mem[537]=8'h82; mem[538]=8'h83; mem[539]=8'h84; mem[540]=8'h85; mem[541]=8'h86; mem[542]=8'h87; mem[543]=8'h88;
    mem[544]=8'h89; mem[545]=8'h8A; mem[546]=8'h92; mem[547]=8'h93; mem[548]=8'h94; mem[549]=8'h95; mem[550]=8'h96; mem[551]=8'h97;
    mem[552]=8'h98; mem[553]=8'h99; mem[554]=8'h9A; mem[555]=8'hA2; mem[556]=8'hA3; mem[557]=8'hA4; mem[558]=8'hA5; mem[559]=8'hA6;
    mem[560]=8'hA7; mem[561]=8'hA8; mem[562]=8'hA9; mem[563]=8'hAA; mem[564]=8'hB2; mem[565]=8'hB3; mem[566]=8'hB4; mem[567]=8'hB5;
    mem[568]=8'hB6; mem[569]=8'hB7; mem[570]=8'hB8; mem[571]=8'hB9; mem[572]=8'hBA; mem[573]=8'hC2; mem[574]=8'hC3; mem[575]=8'hC4;
    mem[576]=8'hC5; mem[577]=8'hC6; mem[578]=8'hC7; mem[579]=8'hC8; mem[580]=8'hC9; mem[581]=8'hCA; mem[582]=8'hD2; mem[583]=8'hD3;
    mem[584]=8'hD4; mem[585]=8'hD5; mem[586]=8'hD6; mem[587]=8'hD7; mem[588]=8'hD8; mem[589]=8'hD9; mem[590]=8'hDA; mem[591]=8'hE2;
    mem[592]=8'hE3; mem[593]=8'hE4; mem[594]=8'hE5; mem[595]=8'hE6; mem[596]=8'hE7; mem[597]=8'hE8; mem[598]=8'hE9; mem[599]=8'hEA;
    mem[600]=8'hF2; mem[601]=8'hF3; mem[602]=8'hF4; mem[603]=8'hF5; mem[604]=8'hF6; mem[605]=8'hF7; mem[606]=8'hF8; mem[607]=8'hF9;
    mem[608]=8'hFA; mem[609]=8'hFF; mem[610]=8'hDA; mem[611]=8'h00; mem[612]=8'h0C; mem[613]=8'h03; mem[614]=8'h01; mem[615]=8'h00;
    mem[616]=8'h02; mem[617]=8'h11; mem[618]=8'h03; mem[619]=8'h11; mem[620]=8'h00; mem[621]=8'h3F; mem[622]=8'h00;
end

assign q = mem[read_addr];

always @(posedge clk) begin
if (we)
mem[waddr] <= d;
read_addr <= raddr;
end

endmodule
