(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.stop.pid;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.termination;

const
  CPidBitScale = Int64(1000000);
  CMinSoftNovelMicroBits = Int64(25000);
  CMinHardPromoteMicroBits = Int64(150000);
  CMinHardPureSupport = Int64(2);

type
  TPidPolarity = (ppNeutral, ppStop, ppContinue);

  TPidStopOptions = record
    MinSoftNovelMicroBits: Int64;
    MinHardPromoteMicroBits: Int64;
    MinHardPureSupport: Int64;
    EvaluateLinkGiven: Boolean;
    StripRedundantSoft: Boolean;
  end;

  TPidAtoms = record
    Red: Int64;
    UnqX: Int64;
    UnqY: Int64;
    Syn: Int64;
    UnqYShrunk: Int64;
    SynShrunk: Int64;
    ActiveSamples: Int64;
    JointPolarity: TPidPolarity;
    StripRedundantSoft: Boolean;
    PromoteHardGate: Boolean;
  end;

  TPidReading = record
    Present: Boolean;
    Directive: TStopDirective;
    FromLinkGiven: Boolean;
    SourceCloudId: Cardinal;
    Atoms: TPidAtoms;
    RedundantCount: Integer;
  end;

function DefaultPidStopOptions: TPidStopOptions;
function PidReading(const AVote: TStopVote): TPidReading;
function Log2MicroBits(const AValue: QWord): Int64;
function MulDiv64Unsigned(const AA, AB, ADiv: QWord): QWord;
function ComputePidAtoms(const AC: TPidContingency;
  const ACloudStop, ACloudCont, ARevStop, ARevCont: Int64;
  const AValidatedLocal: Boolean;
  const AMinSoftNovelMicroBits: Int64 = CMinSoftNovelMicroBits;
  const AMinHardPromoteMicroBits: Int64 = CMinHardPromoteMicroBits;
  const AMinHardPureSupport: Int64 = CMinHardPureSupport): TPidAtoms;
function PidStopProvider: IStopProvider; overload;
function PidStopProvider(const AOptions: TPidStopOptions): IStopProvider; overload;

implementation

uses
  Math,
  SysUtils,
  fpsha256;

const
  CInvLn2MicroBits = Int64(1442695);
  CInvLn2Nano = QWord(1442695040889);
  CMillerMadow1Df = Int64(721348);
  CMillerMadow2Df = Int64(1442695);

  { Exact Round(Log2(1 + I / 256) * 1000000) for I = 0..256. }
  CLog2MantissaLut: array[0..256] of LongInt = (
          0,   5625,  11227,  16808,  22368,  27906,  33423,  38919,
      44394,  49849,  55282,  60696,  66089,  71462,  76816,  82149,
      87463,  92757,  98032, 103288, 108524, 113742, 118941, 124121,
     129283, 134426, 139551, 144658, 149747, 154818, 159871, 164907,
     169925, 174926, 179909, 184875, 189825, 194757, 199672, 204571,
     209453, 214319, 219169, 224002, 228819, 233620, 238405, 243174,
     247928, 252665, 257388, 262095, 266787, 271463, 276124, 280771,
     285402, 290019, 294621, 299208, 303781, 308339, 312883, 317413,
     321928, 326429, 330917, 335390, 339850, 344296, 348728, 353147,
     357552, 361944, 366322, 370687, 375039, 379378, 383704, 388017,
     392317, 396605, 400879, 405141, 409391, 413628, 417853, 422065,
     426265, 430453, 434628, 438792, 442943, 447083, 451211, 455327,
     459432, 463524, 467606, 471675, 475733, 479780, 483816, 487840,
     491853, 495855, 499846, 503826, 507795, 511753, 515700, 519636,
     523562, 527477, 531381, 535275, 539159, 543032, 546894, 550747,
     554589, 558421, 562242, 566054, 569856, 573647, 577429, 581201,
     584963, 588715, 592457, 596190, 599913, 603626, 607330, 611025,
     614710, 618386, 622052, 625709, 629357, 632995, 636625, 640245,
     643856, 647458, 651052, 654636, 658211, 661778, 665336, 668885,
     672425, 675957, 679480, 682995, 686501, 689998, 693487, 696968,
     700440, 703904, 707359, 710806, 714246, 717676, 721099, 724514,
     727920, 731319, 734710, 738092, 741467, 744834, 748193, 751544,
     754888, 758223, 761551, 764872, 768184, 771489, 774787, 778077,
     781360, 784635, 787903, 791163, 794416, 797662, 800900, 804131,
     807355, 810572, 813781, 816984, 820179, 823367, 826548, 829723,
     832890, 836050, 839204, 842350, 845490, 848623, 851749, 854868,
     857981, 861087, 864186, 867279, 870365, 873444, 876517, 879583,
     882643, 885696, 888743, 891784, 894818, 897845, 900867, 903882,
     906891, 909893, 912889, 915879, 918863, 921841, 924813, 927778,
     930737, 933691, 936638, 939579, 942515, 945444, 948367, 951285,
     954196, 957102, 960002, 962896, 965784, 968667, 971544, 974415,
     977280, 980140, 982994, 985842, 988685, 991522, 994353, 997179,
    1000000
  );

type
  IPidDetails = interface(IInterface)
    ['{C71E5F38-29A4-48D6-8C3B-9E502A74D6C3}']
    function Reading: TPidReading;
  end;

  TPidDetails = class(TInterfacedObject, IPidDetails)
  private
    FReading: TPidReading;
  public
    constructor Create(const AReading: TPidReading);
    function Reading: TPidReading;
  end;

  TPidStopProvider = class(TStopProviderBase,
    IStopConfiguration, IStopBoundaryProvider)
  private
    FOptions: TPidStopOptions;
  public
    constructor Create; overload; override;
    constructor Create(const AOptions: TPidStopOptions); reintroduce;
      overload; virtual;
    class function Family: String; override;
    function ConfigurationKey: String;
    function NeedsTopology: Boolean; override;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote); override;
  end;
  TPidStopProviderClass = class of TPidStopProvider;

function ClampUnit(const AValue: Double): Double;
begin
  if IsNan(AValue) or IsInfinite(AValue) then
  begin
    Exit(0.0);
  end;
  Result := Max(0.0, Min(1.0, AValue));
end;

function ClampCardinal(const AValue: Int64): Cardinal;
begin
  if AValue <= 0 then
  begin
    Exit(0);
  end;
  if AValue >= Int64(High(Cardinal)) then
  begin
    Exit(High(Cardinal));
  end;
  Result := Cardinal(AValue);
end;

function DefaultPidStopOptions: TPidStopOptions;
begin
  Result := Default(TPidStopOptions);
  Result.MinSoftNovelMicroBits := CMinSoftNovelMicroBits;
  Result.MinHardPromoteMicroBits := CMinHardPromoteMicroBits;
  Result.MinHardPureSupport := CMinHardPureSupport;
  Result.EvaluateLinkGiven := True;
  Result.StripRedundantSoft := True;
end;

procedure CheckPidOptions(const AOptions: TPidStopOptions);
begin
  if (AOptions.MinSoftNovelMicroBits < 0) or
    (AOptions.MinHardPromoteMicroBits < 0) or
    (AOptions.MinHardPureSupport < 1) then
  begin
    raise EArgumentException.Create('Invalid PID stopping options');
  end;
end;

function PidSettings(const AOptions: TPidStopOptions): RawByteString;
begin
  Result := 'pid-v1/' + IntToStr(AOptions.MinSoftNovelMicroBits) + '/' +
    IntToStr(AOptions.MinHardPromoteMicroBits) + '/' +
    IntToStr(AOptions.MinHardPureSupport) + '/' +
    IntToStr(Ord(AOptions.EvaluateLinkGiven)) + '/' +
    IntToStr(Ord(AOptions.StripRedundantSoft));
end;

constructor TPidDetails.Create(const AReading: TPidReading);
begin
  inherited Create;
  FReading := AReading;
end;

function TPidDetails.Reading: TPidReading;
begin
  Result := FReading;
end;

function PidReading(const AVote: TStopVote): TPidReading;
var
  LDetails: IPidDetails;
begin
  Result := Default(TPidReading);
  if Supports(AVote.Details, IPidDetails, LDetails) then
  begin
    Result := LDetails.Reading;
  end;
end;

function BitScanHigh64(const AValue: QWord): Integer; inline;
var
  LWork: QWord;
begin
  Result := 0;
  LWork := AValue;
  if (LWork shr 32) <> 0 then
  begin
    LWork := LWork shr 32;
    Inc(Result, 32);
  end;
  if (LWork shr 16) <> 0 then
  begin
    LWork := LWork shr 16;
    Inc(Result, 16);
  end;
  if (LWork shr 8) <> 0 then
  begin
    LWork := LWork shr 8;
    Inc(Result, 8);
  end;
  if (LWork shr 4) <> 0 then
  begin
    LWork := LWork shr 4;
    Inc(Result, 4);
  end;
  if (LWork shr 2) <> 0 then
  begin
    LWork := LWork shr 2;
    Inc(Result, 2);
  end;
  if (LWork shr 1) <> 0 then
  begin
    Inc(Result, 1);
  end;
end;

function Log2MicroBits(const AValue: QWord): Int64;
var
  LCorr: Int64;
  LExp: Integer;
  LFrac: QWord;
  LHi: Int64;
  LIdx: Integer;
  LLo: Int64;
  LNorm: QWord;
  LSecDiff: Int64;
begin
  if AValue <= 1 then
  begin
    Exit(0);
  end;
  LExp := BitScanHigh64(AValue);
  if LExp >= 24 then
  begin
    LNorm := AValue shr (LExp - 24);
  end
  else
  begin
    LNorm := AValue shl (24 - LExp);
  end;
  LIdx := Integer((LNorm shr 16) and $FF);
  LFrac := LNorm and $FFFF;
  LLo := CLog2MantissaLut[LIdx];
  LHi := CLog2MantissaLut[LIdx + 1];
  { Second-order concave interpolation keeps error <= 1 microbit on 256 bins. }
  if LIdx < 255 then
  begin
    LSecDiff := (LHi - LLo) - (Int64(CLog2MantissaLut[LIdx + 2]) - LHi);
  end
  else
  begin
    LSecDiff := (Int64(CLog2MantissaLut[255]) -
      Int64(CLog2MantissaLut[254])) - (LHi - LLo);
  end;
  LCorr := (LSecDiff * Int64(LFrac) * Int64(65536 - LFrac) +
    (Int64(1) shl 32)) shr 33;
  Result := Int64(LExp) * CPidBitScale + LLo +
    (((LHi - LLo) * Int64(LFrac) + 32768) shr 16) + LCorr;
end;

function Log2RatioMicroBits(const ANumA, ANumB, ADenA, ADenB: Int64): Int64; inline;
begin
  Result := (Log2MicroBits(QWord(ANumA)) + Log2MicroBits(QWord(ANumB))) -
    (Log2MicroBits(QWord(ADenA)) + Log2MicroBits(QWord(ADenB)));
end;

procedure AddU64WithCarry(var ALo, AHi: QWord; const ADelta: QWord); inline;
var
  LSpace: QWord;
begin
  LSpace := High(QWord) - ALo;
  if ADelta > LSpace then
  begin
    Inc(AHi);
    ALo := (ADelta - LSpace) - 1;
  end
  else
  begin
    ALo := ALo + ADelta;
  end;
end;

procedure MulU64Full(const AA, AB: QWord; out ALo, AHi: QWord); inline;
var
  LAHi: QWord;
  LALo: QWord;
  LBHi: QWord;
  LBLo: QWord;
  LMid1: QWord;
  LMid2: QWord;
begin
  LAHi := AA shr 32;
  LALo := AA and QWord($FFFFFFFF);
  LBHi := AB shr 32;
  LBLo := AB and QWord($FFFFFFFF);
  ALo := LALo * LBLo;
  LMid1 := LAHi * LBLo;
  LMid2 := LALo * LBHi;
  AHi := LAHi * LBHi + (LMid1 shr 32) + (LMid2 shr 32);
  AddU64WithCarry(ALo, AHi, (LMid1 and QWord($FFFFFFFF)) shl 32);
  AddU64WithCarry(ALo, AHi, (LMid2 and QWord($FFFFFFFF)) shl 32);
end;

function ProductsEqualU64(const AA1, AB1, AA2, AB2: QWord): Boolean; inline;
var
  LHi1: QWord;
  LHi2: QWord;
  LLo1: QWord;
  LLo2: QWord;
begin
  MulU64Full(AA1, AB1, LLo1, LHi1);
  MulU64Full(AA2, AB2, LLo2, LHi2);
  Result := (LLo1 = LLo2) and (LHi1 = LHi2);
end;

function MulDiv64Unsigned(const AA, AB, ADiv: QWord): QWord;
var
  LBit: Integer;
  LCarry: Boolean;
  LHi: QWord;
  LLo: QWord;
  LQuot: QWord;
  LRem: QWord;
  LShifted: QWord;
begin
  { Exact overflow-safe 128-bit (AA * AB) div ADiv (Win32/Win64 bit-exact). }
  if (AA = 0) or (AB = 0) or (ADiv = 0) then
  begin
    Exit(0);
  end;
  MulU64Full(AA, AB, LLo, LHi);
  if LHi = 0 then
  begin
    Exit(LLo div ADiv);
  end;
  LRem := LHi mod ADiv;
  LQuot := 0;
  for LBit := 63 downto 0 do
  begin
    LCarry := (LRem shr 63) <> 0;
    LShifted := ((LRem and QWord($7FFFFFFFFFFFFFFF)) shl 1) or
      ((LLo shr LBit) and QWord(1));
    if LCarry then
    begin
      { 2*LRem + bit - ADiv = LShifted + (2^64 - ADiv), guaranteed <= High(QWord). }
      LRem := LShifted + (High(QWord) - ADiv) + QWord(1);
      LQuot := LQuot or (QWord(1) shl LBit);
    end
    else if LShifted >= ADiv then
    begin
      LRem := LShifted - ADiv;
      LQuot := LQuot or (QWord(1) shl LBit);
    end
    else
    begin
      LRem := LShifted;
    end;
  end;
  Result := LQuot;
end;

function ComputePidAtoms(const AC: TPidContingency;
  const ACloudStop, ACloudCont, ARevStop, ARevCont: Int64;
  const AValidatedLocal: Boolean;
  const AMinSoftNovelMicroBits: Int64;
  const AMinHardPromoteMicroBits: Int64;
  const AMinHardPureSupport: Int64): TPidAtoms;
var
  LE: Integer;
  LIX: Int64;
  LIXY: Int64;
  LIY: Int64;
  LJointTotal: Int64;
  LMargE: array[0..1] of Int64;
  LMargX: array[0..1] of Int64;
  LMargY: array[0..1] of Int64;
  LMinSpec: Int64;
  LN00: array[0..1] of Int64;
  LN01: array[0..1] of Int64;
  LN10: array[0..1] of Int64;
  LN11: array[0..1] of Int64;
  LNAct: Int64;
  LNRev: Int64;
  LSpecX: array[0..1] of Int64;
  LSpecXY: array[0..1] of Int64;
  LSpecY: array[0..1] of Int64;
  LStopScaled: QWord;

  procedure AddActiveTerm(var AAccum: Int64;
    const ACell, AMargS, AMargE: Int64); inline;
  begin
    if (ACell > 0) and (AMargS > 0) and (AMargE > 0) then
    begin
      Inc(AAccum, ACell * Log2RatioMicroBits(ACell, LNRev, AMargS, AMargE));
    end;
  end;

  procedure AddBackgroundTerm(var AAccum: Int64;
    const AActiveS, AActiveE, AMargE: Int64);
  var
    LAbsTerm1: QWord;
    LCell: Int64;
    LDeltaMicro: QWord;
    LMargS: Int64;
    LNegTerm: Int64;
    LP0Nano: QWord;
    LPosTerm: Int64;
    LQNano: QWord;
    LRNano: QWord;
    LTerm1: Int64;
    LTerm2: Int64;
    LTerm3: Int64;
  begin
    { Exact cancellation-free n_0e * Log2((n_0e * N_rev) / (n_0 * n_.e)).
      Uses 3-term Mercator expansion when active mass is small relative to N_rev
      so Log2 rounding is never amplified by N_rev = 10^9..10^15. }
    LCell := AMargE - AActiveE;
    LMargS := LNRev - AActiveS;
    if (LCell <= 0) or (LMargS <= 0) or (AMargE <= 0) then
    begin
      Exit;
    end;
    if (AActiveS < (LNRev div 64)) and (AActiveE < (AMargE div 64)) then
    begin
      LP0Nano := MulDiv64Unsigned(QWord(LCell), CInvLn2Nano, QWord(LMargS));
      LQNano := MulDiv64Unsigned(QWord(LCell), CInvLn2Nano, QWord(AMargE));
      LRNano := MulDiv64Unsigned(LQNano, QWord(LNRev), QWord(LMargS));
      LPosTerm := Int64(MulDiv64Unsigned(QWord(AActiveS), LP0Nano,
        QWord(CPidBitScale)));
      LNegTerm := Int64(MulDiv64Unsigned(QWord(AActiveE), LRNano,
        QWord(CPidBitScale)));
      LTerm1 := LPosTerm - LNegTerm;
      if LTerm1 >= 0 then
      begin
        LAbsTerm1 := QWord(LTerm1);
      end
      else
      begin
        LAbsTerm1 := QWord(-LTerm1);
      end;
      LDeltaMicro := MulDiv64Unsigned(LAbsTerm1, QWord(CPidBitScale),
        QWord(LCell));
      LTerm2 := Int64(MulDiv64Unsigned(LAbsTerm1, LDeltaMicro,
        QWord(2) * QWord(CInvLn2MicroBits) * QWord(CPidBitScale)));
      LTerm3 := Int64(MulDiv64Unsigned(QWord(LTerm2), LDeltaMicro * QWord(2),
        QWord(3) * QWord(CInvLn2MicroBits) * QWord(CPidBitScale)));
      if LTerm1 >= 0 then
      begin
        Inc(AAccum, LTerm1 - LTerm2 + LTerm3);
      end
      else
      begin
        Inc(AAccum, LTerm1 - LTerm2 - LTerm3);
      end;
    end
    else
    begin
      Inc(AAccum, LCell * Log2RatioMicroBits(LCell, LNRev, LMargS, AMargE));
    end;
  end;

begin
  Result := Default(TPidAtoms);
  { The fixed-point accumulators store sample-weighted microbits in Int64.
    Abstain before either the revision total or its scaled information can
    overflow. This is far above the supported multi-gigabyte corpus range. }
  if (ARevStop < 0) or (ARevCont < 0) or
    (ARevStop > High(Int64) - ARevCont) or
    (ARevStop + ARevCont > High(Int64) div CPidBitScale) then
  begin
    Exit;
  end;
  LN11[1] := Int64(AC.JointStop);
  LN11[0] := Int64(AC.JointCont);
  LN10[1] := Int64(AC.LocalOnlyStop);
  LN10[0] := Int64(AC.LocalOnlyCont);
  LN01[1] := ACloudStop - LN11[1];
  LN01[0] := ACloudCont - LN11[0];
  LN00[1] := ARevStop - LN11[1] - LN10[1] - LN01[1];
  LN00[0] := ARevCont - LN11[0] - LN10[0] - LN01[0];
  if (LN01[0] < 0) or (LN01[1] < 0) or (LN00[0] < 0) or (LN00[1] < 0) then
  begin
    Exit;
  end;
  LNRev := ARevStop + ARevCont;
  LNAct := LN11[0] + LN11[1] + LN10[0] + LN10[1] + LN01[0] + LN01[1];
  Result.ActiveSamples := LNAct;
  if (LNRev <= 0) or (LNAct <= 0) then
  begin
    Exit;
  end;
  LMargE[0] := ARevCont;
  LMargE[1] := ARevStop;
  LMargX[1] := LN11[0] + LN11[1] + LN10[0] + LN10[1];
  LMargX[0] := LNRev - LMargX[1];
  LMargY[1] := LN11[0] + LN11[1] + LN01[0] + LN01[1];
  LMargY[0] := LNRev - LMargY[1];

  LIX := 0;
  LIY := 0;
  LIXY := 0;
  for LE := 0 to 1 do
  begin
    LSpecX[LE] := 0;
    LSpecY[LE] := 0;
    LSpecXY[LE] := 0;
    AddActiveTerm(LSpecX[LE], LN11[LE] + LN10[LE], LMargX[1], LMargE[LE]);
    AddBackgroundTerm(LSpecX[LE], LMargX[1], LN11[LE] + LN10[LE], LMargE[LE]);
    AddActiveTerm(LSpecY[LE], LN11[LE] + LN01[LE], LMargY[1], LMargE[LE]);
    AddBackgroundTerm(LSpecY[LE], LMargY[1], LN11[LE] + LN01[LE], LMargE[LE]);
    AddActiveTerm(LSpecXY[LE], LN11[LE], LN11[0] + LN11[1], LMargE[LE]);
    AddActiveTerm(LSpecXY[LE], LN10[LE], LN10[0] + LN10[1], LMargE[LE]);
    AddActiveTerm(LSpecXY[LE], LN01[LE], LN01[0] + LN01[1], LMargE[LE]);
    AddBackgroundTerm(LSpecXY[LE], LNAct,
      LN11[LE] + LN10[LE] + LN01[LE], LMargE[LE]);
    if LSpecX[LE] < 0 then
    begin
      LSpecX[LE] := 0;
    end;
    if LSpecY[LE] < 0 then
    begin
      LSpecY[LE] := 0;
    end;
    if LSpecXY[LE] < LSpecX[LE] then
    begin
      LSpecXY[LE] := LSpecX[LE];
    end;
    if LSpecXY[LE] < LSpecY[LE] then
    begin
      LSpecXY[LE] := LSpecY[LE];
    end;
    if LSpecX[LE] <= LSpecY[LE] then
    begin
      LMinSpec := LSpecX[LE];
    end
    else
    begin
      LMinSpec := LSpecY[LE];
    end;
    Inc(Result.Red, LMinSpec div LNAct);
    Inc(LIX, LSpecX[LE] div LNAct);
    Inc(LIY, LSpecY[LE] div LNAct);
    Inc(LIXY, LSpecXY[LE] div LNAct);
  end;
  Result.UnqX := LIX - Result.Red;
  Result.UnqY := LIY - Result.Red;
  Result.Syn := LIXY - LIX - LIY + Result.Red;
  if Result.UnqX < 0 then
  begin
    Result.UnqX := 0;
  end;
  if Result.UnqY < 0 then
  begin
    Result.UnqY := 0;
  end;
  if Result.Syn < 0 then
  begin
    Result.Syn := 0;
  end;

  Result.UnqYShrunk := Result.UnqY - (CMillerMadow1Df div LNAct);
  if Result.UnqYShrunk < 0 then
  begin
    Result.UnqYShrunk := 0;
  end;
  Result.SynShrunk := Result.Syn - (CMillerMadow2Df div LNAct);
  if Result.SynShrunk < 0 then
  begin
    Result.SynShrunk := 0;
  end;

  LJointTotal := LN11[0] + LN11[1];
  if (LN11[1] > 0) and (LN11[0] = 0) then
  begin
    Result.JointPolarity := ppStop;
  end
  else if (LN11[0] > 0) and (LN11[1] = 0) then
  begin
    Result.JointPolarity := ppContinue;
  end
  else if LJointTotal > 0 then
  begin
    LStopScaled := MulDiv64Unsigned(QWord(LN11[1]), QWord(LNRev),
      QWord(LJointTotal));
    if LStopScaled > QWord(ARevStop) then
    begin
      Result.JointPolarity := ppStop;
    end
    else
    begin
      Result.JointPolarity := ppContinue;
    end;
  end;

  Result.StripRedundantSoft :=
    (Result.UnqY + Result.Syn <= AMinSoftNovelMicroBits);
  Result.PromoteHardGate := AValidatedLocal and
    (LJointTotal >= AMinHardPureSupport) and
    ((LN11[0] = 0) or (LN11[1] = 0)) and
    ((Result.SynShrunk >= AMinHardPromoteMicroBits) or
    (Result.UnqYShrunk >= AMinHardPromoteMicroBits));
end;

function PidStopProvider: IStopProvider;
begin
  Result := StopProviders.Instantiate(TPidStopProvider.Family);
end;

function PidStopProvider(const AOptions: TPidStopOptions): IStopProvider;
begin
  Result := TPidStopProviderClass(
    StopProviders.Require(TPidStopProvider.Family)).Create(AOptions);
end;

constructor TPidStopProvider.Create;
begin
  Create(DefaultPidStopOptions);
end;

constructor TPidStopProvider.Create(const AOptions: TPidStopOptions);
begin
  inherited Create;
  CheckPidOptions(AOptions);
  FOptions := AOptions;
end;

class function TPidStopProvider.Family: String;
begin
  Result := 'pid';
end;

function TPidStopProvider.ConfigurationKey: String;
var
  LBytes: TBytes;
  LDigest: AnsiString;
  LSettings: RawByteString;
begin
  LSettings := PidSettings(FOptions);
  if LSettings = PidSettings(DefaultPidStopOptions) then
  begin
    Exit('');
  end;
  SetLength(LBytes, Length(LSettings));
  if Length(LSettings) > 0 then
  begin
    Move(LSettings[1], LBytes[0], Length(LSettings));
  end;
  TSHA256.DigestHexa(LBytes, LDigest);
  Result := LowerCase(String(LDigest));
end;

function TPidStopProvider.NeedsTopology: Boolean;
begin
  Result := False;
end;

function PidHasCounts(const APid: TPidContingency): Boolean;
begin
  Result := (APid.JointStop > 0) or (APid.JointCont > 0) or
    (APid.LocalOnlyStop > 0) or (APid.LocalOnlyCont > 0);
end;

procedure AppendRedundantId(var AIds: TCloudIds; const ACloudId: Cardinal);
var
  LIndex: Integer;
begin
  if ACloudId = 0 then
  begin
    Exit;
  end;
  for LIndex := 0 to High(AIds) do
  begin
    if AIds[LIndex] = ACloudId then
    begin
      Exit;
    end;
  end;
  SetLength(AIds, Length(AIds) + 1);
  AIds[High(AIds)] := ACloudId;
end;

function NovelScore(const AAtoms: TPidAtoms): Int64;
begin
  Result := AAtoms.UnqY + AAtoms.Syn;
end;

function ShrunkNovelScore(const AAtoms: TPidAtoms): Int64;
begin
  Result := Max(AAtoms.UnqYShrunk, AAtoms.SynShrunk);
end;

procedure EstimateNeutralYMarginals(const APid: TPidContingency;
  const ARevStop, ARevCont: Int64; out ACloudStop, ACloudCont: Int64);
var
  LGlobalCont: Int64;
  LGlobalStop: Int64;
  LJointCont: Int64;
  LJointStop: Int64;
  LLinkCont: Int64;
  LLinkStop: Int64;
  LLocalCont: Int64;
  LLocalStop: Int64;
  LNeedCont: Int64;
  LNeedStop: Int64;
  LSameRatio: Boolean;
begin
  LJointStop := Int64(APid.JointStop);
  LJointCont := Int64(APid.JointCont);
  LLocalStop := Int64(APid.LocalOnlyStop);
  LLocalCont := Int64(APid.LocalOnlyCont);
  LGlobalStop := LJointStop + LLocalStop;
  LGlobalCont := LJointCont + LLocalCont;
  { Check whether Y shifts the stopping ratio relative to X alone. }
  LSameRatio := ProductsEqualU64(QWord(LJointStop), QWord(LGlobalCont),
    QWord(LJointCont), QWord(LGlobalStop));
  if LSameRatio or (ARevStop <= 0) or (ARevCont <= 0) then
  begin
    ACloudStop := LJointStop;
    ACloudCont := LJointCont;
    Exit;
  end;
  { Uninformative neutral-marginal Y prior bounded by local opposing mass so
    skewed corpora (e.g. 90 MB enwik8) never dilute N_act. }
  LLinkStop := Int64(MulDiv64Unsigned(QWord(LJointStop), QWord(ARevCont),
    QWord(ARevStop)));
  LLinkCont := Int64(MulDiv64Unsigned(QWord(LJointCont), QWord(ARevStop),
    QWord(ARevCont)));
  if LLinkStop > LJointCont then
  begin
    LNeedCont := Min(ARevCont - LGlobalCont,
      Min(LLinkStop - LJointCont, LLocalCont));
    ACloudStop := LJointStop;
    ACloudCont := LJointCont + Max(Int64(0), LNeedCont);
  end
  else if LLinkCont > LJointStop then
  begin
    LNeedStop := Min(ARevStop - LGlobalStop,
      Min(LLinkCont - LJointStop, LLocalStop));
    ACloudStop := LJointStop + Max(Int64(0), LNeedStop);
    ACloudCont := LJointCont;
  end
  else
  begin
    ACloudStop := LJointStop;
    ACloudCont := LJointCont;
  end;
end;

procedure TPidStopProvider.Evaluate(const AStep: TStopStep;
  const AParent: IStopState; out AChild: IStopState; out AVote: TStopVote);
var
  LAllRedundant: Boolean;
  LAtoms: TPidAtoms;
  LBestForbidAtoms: TPidAtoms;
  LBestForbidCloud: Cardinal;
  LBestForbidFromLink: Boolean;
  LBestRequireAtoms: TPidAtoms;
  LBestRequireCloud: Cardinal;
  LBestRequireFromLink: Boolean;
  LBestSoftAtoms: TPidAtoms;
  LBestSoftCloud: Cardinal;
  LBestSoftConf: Double;
  LBestSoftFromLink: Boolean;
  LBestSoftNovel: Int64;
  LBestSoftStop: Double;
  LCloud: TStopCloudEvidence;
  LCloudCont: Int64;
  LCloudStop: Int64;
  LEvaluatedCloudPid: Boolean;
  LHasAnyConditioned: Boolean;
  LHasForbid: Boolean;
  LHasRequire: Boolean;
  LHasSoft: Boolean;
  LIndex: Integer;
  LNovel: Int64;
  LReading: TPidReading;
  LSoftConf: Double;
  LSoftPid: TPidContingency;
  LSoftStop: Double;
  LTotalInfo: Int64;

  procedure ConsiderCandidate(const AAtoms: TPidAtoms;
    const APid: TPidContingency; const ACloudId: Cardinal;
    const AFromLink: Boolean);
  var
    LJointTotal: Int64;
  begin
    if AAtoms.ActiveSamples <= 0 then
    begin
      Exit;
    end;
    if AAtoms.PromoteHardGate then
    begin
      if AAtoms.JointPolarity = ppStop then
      begin
        if (not LHasRequire) or
          (ShrunkNovelScore(AAtoms) > ShrunkNovelScore(LBestRequireAtoms)) or
          ((ShrunkNovelScore(AAtoms) = ShrunkNovelScore(LBestRequireAtoms)) and
          (ACloudId < LBestRequireCloud)) then
        begin
          LHasRequire := True;
          LBestRequireAtoms := AAtoms;
          LBestRequireCloud := ACloudId;
          LBestRequireFromLink := AFromLink;
        end;
      end
      else if AAtoms.JointPolarity = ppContinue then
      begin
        if (not LHasForbid) or
          (ShrunkNovelScore(AAtoms) > ShrunkNovelScore(LBestForbidAtoms)) or
          ((ShrunkNovelScore(AAtoms) = ShrunkNovelScore(LBestForbidAtoms)) and
          (ACloudId < LBestForbidCloud)) then
        begin
          LHasForbid := True;
          LBestForbidAtoms := AAtoms;
          LBestForbidCloud := ACloudId;
          LBestForbidFromLink := AFromLink;
        end;
      end;
      Exit;
    end;
    if AAtoms.StripRedundantSoft then
    begin
      Exit;
    end;
    LJointTotal := Int64(APid.JointStop) + Int64(APid.JointCont);
    if LJointTotal <= 0 then
    begin
      Exit;
    end;
    LNovel := NovelScore(AAtoms);
    LTotalInfo := Max(Int64(1), AAtoms.Red + LNovel);
    LSoftConf := ClampUnit(Double(LNovel) / Double(LTotalInfo));
    LSoftStop := ClampUnit(Double(APid.JointStop) / Double(LJointTotal));
    if (not LHasSoft) or (LNovel > LBestSoftNovel) or
      ((LNovel = LBestSoftNovel) and (ACloudId < LBestSoftCloud)) then
    begin
      LHasSoft := True;
      LBestSoftNovel := LNovel;
      LBestSoftConf := LSoftConf;
      LBestSoftStop := LSoftStop;
      LBestSoftAtoms := AAtoms;
      LBestSoftCloud := ACloudId;
      LBestSoftFromLink := AFromLink;
    end;
  end;

  procedure EvaluateLinkGiven(const ALink: TIslandLink;
    const AGlobalStop, AGlobalCont: Int64);
  var
    LEffGlobalCont: Int64;
    LEffGlobalStop: Int64;
    LEffLocalCont: Int64;
    LEffLocalStop: Int64;
    LEffRevCont: Int64;
    LEffRevStop: Int64;
    LEvalAtoms: TPidAtoms;
    LEvalCloudCont: Int64;
    LEvalCloudStop: Int64;
    LEvalJointCont: Int64;
    LEvalJointStop: Int64;
    LEvalPid: TPidContingency;
    LEvalValidated: Boolean;
  begin
    if (ALink.Given = '') or (ALink.Support <= 0) then
    begin
      Exit;
    end;
    LEvalJointStop := Max(Int64(0), Min(ALink.Support, ALink.Stops));
    LEvalJointCont := Max(Int64(0), ALink.Support - LEvalJointStop);
    LEffGlobalStop := Max(LEvalJointStop, AGlobalStop);
    LEffGlobalCont := Max(LEvalJointCont, AGlobalCont);
    LEffLocalStop := LEffGlobalStop - LEvalJointStop;
    LEffLocalCont := LEffGlobalCont - LEvalJointCont;

    LEvalPid := Default(TPidContingency);
    LEvalPid.JointStop := ClampCardinal(LEvalJointStop);
    LEvalPid.JointCont := ClampCardinal(LEvalJointCont);
    LEvalPid.LocalOnlyStop := ClampCardinal(LEffLocalStop);
    LEvalPid.LocalOnlyCont := ClampCardinal(LEffLocalCont);

    LEffRevStop := AStep.RevTotalStop;
    LEffRevCont := AStep.RevTotalCont;
    if (LEffRevStop <= 0) or (LEffRevCont <= 0) then
    begin
      { Balanced conservative fallback when revision totals are unavailable. }
      LEffRevStop := Max(LEffGlobalStop, Max(LEffGlobalCont, Int64(1))) * 2;
      LEffRevCont := LEffRevStop;
    end;
    LEffRevStop := Max(LEffRevStop, LEffGlobalStop);
    LEffRevCont := Max(LEffRevCont, LEffGlobalCont);

    EstimateNeutralYMarginals(LEvalPid, LEffRevStop, LEffRevCont,
      LEvalCloudStop, LEvalCloudCont);

    LEvalValidated := (ALink.Conflict = 0) and
      ((LEvalJointStop = 0) or (LEvalJointCont = 0));
    LEvalAtoms := ComputePidAtoms(LEvalPid, LEvalCloudStop, LEvalCloudCont,
      LEffRevStop, LEffRevCont, LEvalValidated, FOptions.MinSoftNovelMicroBits,
      FOptions.MinHardPromoteMicroBits, FOptions.MinHardPureSupport);
    ConsiderCandidate(LEvalAtoms, LEvalPid, 0, True);
  end;

begin
  AChild := nil;
  AVote := Default(TStopVote);
  LReading := Default(TPidReading);
  LReading.Present := True;
  if AParent <> nil then
  begin
    { Stateless provider; parent state is intentionally unused. }
  end;

  LHasRequire := False;
  LHasForbid := False;
  LHasSoft := False;
  LBestRequireAtoms := Default(TPidAtoms);
  LBestForbidAtoms := Default(TPidAtoms);
  LBestSoftAtoms := Default(TPidAtoms);
  LBestRequireCloud := 0;
  LBestForbidCloud := 0;
  LBestSoftCloud := 0;
  LBestRequireFromLink := False;
  LBestForbidFromLink := False;
  LBestSoftFromLink := False;
  LBestSoftNovel := -1;
  LBestSoftConf := 0.0;
  LBestSoftStop := 0.0;

  LHasAnyConditioned := False;
  for LIndex := 0 to High(AStep.ActiveClouds) do
  begin
    LCloud := AStep.ActiveClouds[LIndex];
    if (LCloud.HasVacuumLink and LCloud.VacuumConditioned) or
      (LCloud.HasCondLink and LCloud.CondLinkConditioned) or
      (LCloud.Cause = ccHistory) then
    begin
      LHasAnyConditioned := True;
      Break;
    end;
  end;

  { Path A: Active clouds (VacuumPid, CondLinkPid, and unconditioned soft echoes). }
  if (AStep.RevTotalStop >= 0) and (AStep.RevTotalCont >= 0) and
    ((AStep.RevTotalStop > 0) or (AStep.RevTotalCont > 0)) and
    (AStep.RevTotalStop <= High(Int64) - AStep.RevTotalCont) then
  begin
    for LIndex := 0 to High(AStep.ActiveClouds) do
    begin
      LCloud := AStep.ActiveClouds[LIndex];
      LEvaluatedCloudPid := False;
      LAllRedundant := True;
      if LCloud.HasVacuumLink and PidHasCounts(LCloud.VacuumPid) then
      begin
        LEvaluatedCloudPid := True;
        EstimateNeutralYMarginals(LCloud.VacuumPid, AStep.RevTotalStop,
          AStep.RevTotalCont, LCloudStop, LCloudCont);
        LAtoms := ComputePidAtoms(LCloud.VacuumPid, LCloudStop,
          LCloudCont, AStep.RevTotalStop, AStep.RevTotalCont,
          LCloud.VacuumHard, FOptions.MinSoftNovelMicroBits,
          FOptions.MinHardPromoteMicroBits, FOptions.MinHardPureSupport);
        if (LAtoms.ActiveSamples > 0) and (not LAtoms.StripRedundantSoft) then
        begin
          LAllRedundant := False;
        end;
        if LAtoms.ActiveSamples <= 0 then
        begin
          LAllRedundant := False;
        end;
        ConsiderCandidate(LAtoms, LCloud.VacuumPid, LCloud.CloudId, False);
      end;
      if LCloud.HasCondLink and PidHasCounts(LCloud.CondLinkPid) then
      begin
        LEvaluatedCloudPid := True;
        EstimateNeutralYMarginals(LCloud.CondLinkPid, AStep.RevTotalStop,
          AStep.RevTotalCont, LCloudStop, LCloudCont);
        LAtoms := ComputePidAtoms(LCloud.CondLinkPid, LCloudStop,
          LCloudCont, AStep.RevTotalStop, AStep.RevTotalCont,
          LCloud.CondLinkHard, FOptions.MinSoftNovelMicroBits,
          FOptions.MinHardPromoteMicroBits, FOptions.MinHardPureSupport);
        if (LAtoms.ActiveSamples > 0) and (not LAtoms.StripRedundantSoft) then
        begin
          LAllRedundant := False;
        end;
        if LAtoms.ActiveSamples <= 0 then
        begin
          LAllRedundant := False;
        end;
        ConsiderCandidate(LAtoms, LCloud.CondLinkPid, LCloud.CloudId, False);
      end;
      if FOptions.StripRedundantSoft and (not LEvaluatedCloudPid) and
        (not LCloud.VacuumHard) and (not LCloud.CondLinkHard) and
        (not LCloud.HasNegSpace) and (Length(LCloud.Obligations) = 0) and
        (LCloud.Cause in [ccPrompt, ccOutput]) then
      begin
        if (LCloud.CloudStop > 0) or (LCloud.CloudCont > 0) then
        begin
          LSoftPid := Default(TPidContingency);
          LSoftPid.JointStop := ClampCardinal(LCloud.CloudStop);
          LSoftPid.JointCont := ClampCardinal(LCloud.CloudCont);
          EstimateNeutralYMarginals(LSoftPid, AStep.RevTotalStop,
            AStep.RevTotalCont, LCloudStop, LCloudCont);
          LAtoms := ComputePidAtoms(LSoftPid, LCloudStop, LCloudCont,
            AStep.RevTotalStop, AStep.RevTotalCont, False,
            FOptions.MinSoftNovelMicroBits, FOptions.MinHardPromoteMicroBits,
            FOptions.MinHardPureSupport);
          if (LAtoms.ActiveSamples > 0) and LAtoms.StripRedundantSoft then
          begin
            AppendRedundantId(AVote.RedundantCloudIds, LCloud.CloudId);
          end;
        end
        else if (not LCloud.Complete) and LHasAnyConditioned then
        begin
          AppendRedundantId(AVote.RedundantCloudIds, LCloud.CloudId);
        end;
      end;
      if FOptions.StripRedundantSoft and LEvaluatedCloudPid and LAllRedundant and
        (not LCloud.VacuumHard) and (not LCloud.CondLinkHard) then
      begin
        AppendRedundantId(AVote.RedundantCloudIds, LCloud.CloudId);
      end;
    end;
  end;

  { Path B: Zero-disk-overhead (Cue = X, Given = Y) PID on Choice.Link or
    surfaced ConditionedCueLink (solving PairedHeaders under longer cues). }
  if FOptions.EvaluateLinkGiven then
  begin
    if (AStep.Choice.Link.Given <> '') and (AStep.Choice.Link.Support > 0) then
    begin
      EvaluateLinkGiven(AStep.Choice.Link, AStep.GlobalCueStop,
        AStep.GlobalCueCont);
    end
    else if AStep.HasConditionedCue and
      (AStep.ConditionedCueLink.Given <> '') and
      (AStep.ConditionedCueLink.Support > 0) then
    begin
      EvaluateLinkGiven(AStep.ConditionedCueLink, AStep.ConditionedCueStop,
        AStep.ConditionedCueCont);
    end;
  end;

  LReading.RedundantCount := Length(AVote.RedundantCloudIds);
  if LHasRequire and LHasForbid then
  begin
    AVote.Directive := sdConflict;
    AVote.StopChance := 0.5;
    AVote.Confidence := 1.0;
    LReading.Directive := sdConflict;
    LReading.SourceCloudId := LBestRequireCloud;
    LReading.FromLinkGiven := LBestRequireFromLink;
    LReading.Atoms := LBestRequireAtoms;
  end
  else if LHasForbid then
  begin
    AVote.Directive := sdForbidStop;
    AVote.StopChance := 0.0;
    AVote.Confidence := 1.0;
    LReading.Directive := sdForbidStop;
    LReading.SourceCloudId := LBestForbidCloud;
    LReading.FromLinkGiven := LBestForbidFromLink;
    LReading.Atoms := LBestForbidAtoms;
  end
  else if LHasRequire then
  begin
    AVote.Directive := sdRequireStop;
    AVote.StopChance := 1.0;
    AVote.Confidence := 1.0;
    LReading.Directive := sdRequireStop;
    LReading.SourceCloudId := LBestRequireCloud;
    LReading.FromLinkGiven := LBestRequireFromLink;
    LReading.Atoms := LBestRequireAtoms;
  end
  else if LHasSoft then
  begin
    AVote.Directive := sdSoft;
    AVote.StopChance := LBestSoftStop;
    AVote.Confidence := LBestSoftConf;
    LReading.Directive := sdSoft;
    LReading.SourceCloudId := LBestSoftCloud;
    LReading.FromLinkGiven := LBestSoftFromLink;
    LReading.Atoms := LBestSoftAtoms;
  end
  else
  begin
    AVote.Directive := sdSoft;
    AVote.StopChance := 0.0;
    AVote.Confidence := 0.0;
    LReading.Directive := sdSoft;
  end;

  AVote.Details := TPidDetails.Create(LReading);
end;

initialization
  StopProviders.RegisterProvider(TPidStopProvider);

end.
