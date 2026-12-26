% Writes reference inputs and outputs from the MATLAB V6 model for the Java port test (TestSS.java).
% Needs: CODE = folder with fit_v6.m and rt_step_v6.m, DATA = folder with live_dry.mat and live_gel.mat, OUT = folder to write to.
addpath(getenv('CODE')); fs=250; A=load(fullfile(getenv('DATA'),'live_gel.mat')); B=load(fullfile(getenv('DATA'),'live_dry.mat')); out=getenv('OUT');
Xc=double(A.X(1:60000,:)); X=double(B.X(1:40000,:)); H=round(fs/4*(0:floor(size(X,1)/62.5))); cue=mod((1:size(Xc,1))'/fs,20)>10;
w=@(n,v) fwrite(fopen(fullfile(out,n),'w','ieee-be'),v,'double','ieee-be'); w('xc.bin',Xc); w('x.bin',X); w('H.bin',H); w('cue.bin',double(cue));
cases={{1:8,2,[]},{6,2,[]},{1:8,2,cue},{1:8,1,[]},{[3 6],1,cue}};
for c=1:numel(cases), ch=cases{c}{1}; m=fit_v6(Xc(:,ch),fs,[],[],cases{c}{2},cases{c}{3}); z=[]; R=[];
  for i=1:numel(H)-1, [z,P,on,S]=rt_step_v6(z,X(H(i)+1:H(i+1),ch),m,false); if ~isnan(S.pOn), R=[R; S.pOn on P(:,end)' S.lo(:,end)' S.hi(:,end)']; end, end %#ok<AGROW>
  w(sprintf('ref%d.bin',c),R'); fprintf('case %d: %d steps, %d cols, nCal %d, kap %.6f\n',c,size(R,1),size(R,2),m.nCal,m.kap); end
tp=dpss(500,2,3); w('dpss500.bin',tp); fclose all; disp done
