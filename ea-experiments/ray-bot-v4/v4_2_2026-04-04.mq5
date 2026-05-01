//+------------------------------------------------------------------+
//|   RAY BOT FINAL EVOLUTION v4.2 — XAUUSD M15                     |
//|                                                                  |
//|   v4.0 : Handles globaux, TP1 partiel, STOPS_LEVEL, Trail ATR   |
//|   v4.1 : LogTradeOutcome, OnTradeTransaction, TriggerExcel       |
//|                                                                  |
//|   v4.2 — Corrections identifiées via analyse Excel réelle :      |
//|   FIX 1 : LogTradeOutcome — direction lue depuis deal ouverture  |
//|            (pas deal fermeture) → Type BUY/SELL correct          |
//|            + delta prix basé sur direction réelle d'ouverture    |
//|            + R:R signe correct (positif=gain, négatif=perte)     |
//|   FIX 2 : ExportSignalLog — ATR en pips cohérent                 |
//|            PriceToPips() au lieu de PriceToPipsTF() (×10 corrigé)|
//|   FIX 3 : Anti-doublon bougie M15 — 1 trade max par bougie       |
//|            lastTradeBar bloque l'ouverture multiple sur le même   |
//|            signal (supprime les positions simultanées parasites)  |
//+------------------------------------------------------------------+
#property strict
#include <Trade\Trade.mqh>
CTrade trade;

//========================== INPUTS ==================================

input double RiskPercent             = 1.0;
input double FixedLot                = 0.01;
input bool   EnableSessionFilter     = false;
input string AllowedSessions         = "07:00-11:30;13:30-20:00";
input int    StopLossPips            = 70;
input int    TakeProfitPips2         = 175;
input bool   UseDynamicTP            = true;
input double SellTPReduction         = 0.90;
input bool   UseATRStopLoss          = false;
input int    ATRStopPeriod           = 14;
input double ATRStopMult             = 2.0;
input ENUM_TIMEFRAMES ATRStopTF      = PERIOD_H1;
input bool   UseHigherTimeframeTrend = true;
input int    EMAHigherPeriod         = 40;
input ENUM_TIMEFRAMES HigherTF       = PERIOD_H4;
input int    EmaFastPeriod           = 9;
input int    EmaSlowPeriod           = 40;
input int    RsiPeriod               = 14;
input bool   UseRSIFilter            = true;
input bool   UseEMA_H4               = true;
input bool   UseCandleFilter         = true;
input bool   EnableNewsFilter        = false;
input string NewsWindows             = "00:30-01:30;12:30-14:30;17:30-19:30";
input int    Slippage                = 60;
input int    MaxDailyTrades          = 8;
input int    MaxConsecutiveLosses    = 2;
input int    MaxOpenPositions        = 3;
input long   MagicNumber             = 70;
input int    MaxSpreadPips           = 30;
input bool   EnableATRVolFilter      = true;
input int    ATRVolPeriod            = 14;
input double AtrMinPips              = 55.0;
input bool   EnableADXFilter         = true;
input int    ADXPeriod               = 14;
input double ADXMinStrength          = 18.0;
input double ADXMaxStrength          = 48.0;
input bool   UseEMA_H1               = true;
input bool   UseATRFilter            = true;
input bool   UseKeyLevelsFilter      = true;
input bool   UseH4TrendStrength      = true;
input double RsiBuyMin               = 18.0;
input double RsiBuyMax               = 85.0;
input double RsiSellMin              = 15.0;
input double RsiSellMax              = 82.0;
input bool   EnableProfitRun         = true;
input int    MaxModifyRetries        = 4;
input ENUM_TIMEFRAMES ATR_TF         = PERIOD_H1;

//========================== VARIABLES GLOBALES =======================

int handleFastEMA  = INVALID_HANDLE;
int handleSlowEMA  = INVALID_HANDLE;
int handleRSI      = INVALID_HANDLE;
int handleATR      = INVALID_HANDLE;
int handleEMAHigh  = INVALID_HANDLE;
int handleADX      = INVALID_HANDLE;

int hADX_H1        = INVALID_HANDLE;
int hATR_H1        = INVALID_HANDLE;
int g_macdH1Handle = INVALID_HANDLE;
int g_stoH1Handle  = INVALID_HANDLE;

int hEMA20_H4      = INVALID_HANDLE;
int hEMA50_H4      = INVALID_HANDLE;
int hEMA200_H4     = INVALID_HANDLE;

double adxBuffer[];
double emaFastBuffer[], emaSlowBuffer[], rsiBuffer[], atrBuffer[], emaHighBuffer[];

int    tradesToday       = 0;
int    lastDay           = -1;
int    consecutiveLosses = 0;

ulong  g_tp1DoneTickets[];

double profitHistory[20];
int    profitIndex      = 0;
bool   profitBufferFull = false;

//========================== FORWARD DECLARATIONS =====================
void ManageOpenPositions();
int  AdjustTP2(ENUM_POSITION_TYPE type);
void PurgeClosedTickets();
void LogTradeOutcome(ulong ticket);
void TriggerExcelReport();

//========================== UTILITAIRES ==============================

double PipsToPrice(const string symbol, const double pips)
{
   if(StringFind(symbol, "XAUUSD") >= 0) return pips * 0.10;
   if(StringFind(symbol, "JPY")    >= 0) return pips * 0.01;
   return pips * 0.0001;
}

double PriceToPips(const string symbol, const double priceDelta)
{
   if(StringFind(symbol, "XAUUSD") >= 0) return priceDelta / 0.10;
   if(StringFind(symbol, "JPY")    >= 0) return priceDelta / 0.01;
   return priceDelta / 0.0001;
}

double PointsPerPip()
{
   return (_Digits == 3 || _Digits == 5) ? 10.0 : 1.0;
}

double PriceToPipsTF(const string sym, double priceDelta)
{
   double point = SymbolInfoDouble(sym, SYMBOL_POINT);
   return priceDelta / (point * PointsPerPip());
}

int CountBotPositions()
{
   int c = 0;
   for(int i = 0; i < PositionsTotal(); i++) {
      ulong ticket = PositionGetTicket(i);
      if(PositionSelectByTicket(ticket))
         if(PositionGetInteger(POSITION_MAGIC) == MagicNumber &&
            PositionGetString(POSITION_SYMBOL) == _Symbol)
            c++;
   }
   return c;
}

//========================== ATR HELPERS ==============================

double GetATR_TF(const string sym, ENUM_TIMEFRAMES tf, int period)
{
   int handle = iATR(sym, tf, period);
   if(handle == INVALID_HANDLE) return 0.0;
   double buf[];
   ArraySetAsSeries(buf, true);
   int copied = CopyBuffer(handle, 0, 0, 1, buf);
   IndicatorRelease(handle);
   return (copied == 1) ? buf[0] : 0.0;
}

double GetATR_H1_Pips()
{
   if(hATR_H1 == INVALID_HANDLE) return 0.0;
   double buf[1];
   if(CopyBuffer(hATR_H1, 0, 0, 1, buf) <= 0) return 0.0;
   return PriceToPips(_Symbol, buf[0]);  // ✅ FIX v4.2 : cohérent avec PriceToPips
}

double GetATRMean_H1(int bars = 100)
{
   if(hATR_H1 == INVALID_HANDLE) return 0.0;
   double atrBuf[];
   ArraySetAsSeries(atrBuf, true);
   if(CopyBuffer(hATR_H1, 0, 0, bars, atrBuf) < bars) return 0.0;
   double sum = 0.0;
   for(int i = 0; i < bars; i++) sum += atrBuf[i];
   return sum / bars;
}

double GetATRPercentile_H1()
{
   if(hATR_H1 == INVALID_HANDLE) return 1.0;
   double atrBuf[1];
   if(CopyBuffer(hATR_H1, 0, 0, 1, atrBuf) != 1) return 1.0;
   double atrMean = GetATRMean_H1(100);
   if(atrMean <= 0.0) return 1.0;
   return atrBuf[0] / atrMean;
}

double GetATR()
{
   if(handleATR == INVALID_HANDLE) return 0.0;
   if(CopyBuffer(handleATR, 0, 0, 1, atrBuffer) <= 0) return 0.0;
   return atrBuffer[0];
}

double GetATRinPips() { return PriceToPips(_Symbol, GetATR()); }  // ✅ FIX v4.2

//========================== ADX HELPERS ==============================

double GetADX_H1_Value()
{
   if(hADX_H1 == INVALID_HANDLE) return 0.0;
   double buf[];
   ArraySetAsSeries(buf, true);
   if(CopyBuffer(hADX_H1, 0, 0, 1, buf) > 0) return buf[0];
   return 0.0;
}

double GetADX_H1_Main()   { return GetADX_H1_Value(); }

double GetADX_H1_PlusDI()
{
   if(hADX_H1 == INVALID_HANDLE) return 0.0;
   double buf[1];
   if(CopyBuffer(hADX_H1, 1, 0, 1, buf) != 1) return 0.0;
   return buf[0];
}

double GetADX_H1_MinusDI()
{
   if(hADX_H1 == INVALID_HANDLE) return 0.0;
   double buf[1];
   if(CopyBuffer(hADX_H1, 2, 0, 1, buf) != 1) return 0.0;
   return buf[0];
}

double GetADXSlope_H1()
{
   if(hADX_H1 == INVALID_HANDLE) return 0.0;
   double adxBuf[2];
   if(CopyBuffer(hADX_H1, 0, 0, 2, adxBuf) != 2) return 0.0;
   return adxBuf[0] - adxBuf[1];
}

double GetCachedADX()
{
   static double   cachedADX = 0.0;
   static datetime lastBar   = 0;
   datetime currentBar = iTime(_Symbol, PERIOD_H1, 0);
   if(currentBar != lastBar) {
      cachedADX = GetADX_H1_Value();
      lastBar   = currentBar;
   }
   return cachedADX;
}

//========================== MACD / STOCH ============================

bool GetMACDMomentum(bool isBuy)
{
   if(g_macdH1Handle == INVALID_HANDLE) return true;
   double macdMain[2], macdSignal[2];
   if(CopyBuffer(g_macdH1Handle, 0, 0, 2, macdMain)   < 2) return true;
   if(CopyBuffer(g_macdH1Handle, 1, 0, 2, macdSignal) < 2) return true;
   if(isBuy)  return (macdMain[1] > macdSignal[1]);
   else       return (macdMain[1] < macdSignal[1]);
}

bool GetStochasticFilter(bool isBuy)
{
   if(g_stoH1Handle == INVALID_HANDLE) return true;
   double stoMain[2], stoSignal[2];
   if(CopyBuffer(g_stoH1Handle, 0, 0, 2, stoMain)   < 2) return true;
   if(CopyBuffer(g_stoH1Handle, 1, 0, 2, stoSignal) < 2) return true;
   if(isBuy)  return (stoMain[1] < 78.0);
   else       return (stoMain[1] > 22.0);
}

//========================== SCORE MOMENTUM ===========================

int MomentumScore(bool isBuy, double rsiH1, double adxVal)
{
   int score = 0;
   if(UseRSIFilter) {
      double minRSI = isBuy ? RsiBuyMin  : RsiSellMin;
      double maxRSI = isBuy ? RsiBuyMax  : RsiSellMax;
      if(adxVal > 25.0) { minRSI -= 5.0; maxRSI += 5.0; }
      if(rsiH1 >= minRSI && rsiH1 <= maxRSI) score++;
   } else score++;
   if(GetMACDMomentum(isBuy)) score++;
   if(GetStochasticFilter(isBuy)) score++;
   return score;
}

//========================== FILTERS ==================================

bool IsSpreadAcceptable()
{
   long spreadPoints = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   if(spreadPoints > MaxSpreadPips) {
      PrintFormat("⛔ Spread: %d pts > %d pts max", spreadPoints, MaxSpreadPips);
      return false;
   }
   return true;
}

bool PassesATRVolatilityFilter()
{
   if(!EnableATRVolFilter) return true;
   double atrPips = GetATR_H1_Pips();
   if(atrPips <= 0.0) return true;
   if(atrPips < AtrMinPips) {
      PrintFormat("⛔ ATR H1: %.0f < %.0f pips", atrPips, AtrMinPips);
      return false;
   }
   return true;
}

bool PassesADXFilter()
{
   if(!EnableADXFilter) return true;
   double adxVal = GetCachedADX();
   if(adxVal < ADXMinStrength) {
      PrintFormat("⛔ ADX global: %.1f < %.1f", adxVal, ADXMinStrength);
      return false;
   }
   return true;
}

bool IsNewsTime()
{
   if(!EnableNewsFilter) return false;
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   return ((dt.min >= 0 && dt.min <= 3) || (dt.min >= 57 && dt.min <= 59));
}

bool IsSessionAllowed()
{
   if(!EnableSessionFilter) return true;
   MqlDateTime tm;
   TimeToStruct(TimeCurrent(), tm);
   int timeNow = tm.hour * 60 + tm.min;
   string sessions[];
   int nb = StringSplit(AllowedSessions, ';', sessions);
   for(int i = 0; i < nb; i++) {
      string range[];
      if(StringSplit(sessions[i], '-', range) == 2) {
         int start = (int)StringToInteger(StringSubstr(range[0], 0, 2)) * 60 +
                     (int)StringToInteger(StringSubstr(range[0], 3, 2));
         int end   = (int)StringToInteger(StringSubstr(range[1], 0, 2)) * 60 +
                     (int)StringToInteger(StringSubstr(range[1], 3, 2));
         if(timeNow >= start && timeNow <= end) return true;
      }
   }
   return false;
}

//========================== COWORK / NEWS ============================

void ExportSignalLog(string direction, double adx, double rsi,
                     double atr, bool validated)
{
   // ✅ FIX v4.2 : atr déjà en pips depuis GetATRinPips() — pas de reconversion
   string filename = "XAUUSD_signals_" +
                     TimeToString(TimeCurrent(), TIME_DATE) + ".csv";
   int handle = FileOpen(filename,
                FILE_WRITE|FILE_READ|FILE_CSV|FILE_ANSI|FILE_SHARE_READ, ',');
   if(handle == INVALID_HANDLE) return;
   FileSeek(handle, 0, SEEK_END);
   if(FileTell(handle) == 0)
      FileWrite(handle, "DateTime","Direction","ADX","RSI","ATR_Pips","Status");
   FileWrite(handle,
             TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES),
             direction,
             DoubleToString(adx, 2),
             DoubleToString(rsi, 2),
             DoubleToString(atr, 2),
             validated ? "VALIDE" : "REJETE");
   FileClose(handle);
}

void RequestNewsCheck()
{
   static datetime lastRequest = 0;
   if(TimeCurrent() - lastRequest < 60) return;
   lastRequest = TimeCurrent();
   int handle = FileOpen("news_check_request.txt",
                         FILE_WRITE|FILE_ANSI|FILE_SHARE_READ);
   if(handle != INVALID_HANDLE) {
      FileWrite(handle, TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES));
      FileClose(handle);
   }
}

bool IsNewsClear()
{
   int handle = FileOpen("news_block.txt",
                         FILE_READ|FILE_ANSI|FILE_SHARE_WRITE);
   if(handle == INVALID_HANDLE) return true;
   string status = "";
   while(!FileIsEnding(handle)) status += FileReadString(handle);
   FileClose(handle);
   if(StringFind(status, "BLOCK") >= 0) {
      PrintFormat("⛔ NEWS BLOCK Cowork: %s", status);
      return false;
   }
   return true;
}

//========================== TREND FILTERS ============================

double GetEMA_H4_Cached(int handleH4)
{
   if(handleH4 == INVALID_HANDLE) return 0.0;
   double buf[1];
   if(CopyBuffer(handleH4, 0, 0, 1, buf) <= 0) return 0.0;
   return buf[0];
}

bool IsH4TrendStrong()
{
   double ema20 = GetEMA_H4_Cached(hEMA20_H4);
   double ema50 = GetEMA_H4_Cached(hEMA50_H4);
   if(ema20 <= 0.0 || ema50 <= 0.0) return true;
   double emaDiff = PriceToPips(_Symbol, MathAbs(ema20 - ema50));
   return (emaDiff >= 70.0);
}

bool IsCandleBodySignificant()
{
   double close1 = iClose(_Symbol, PERIOD_M15, 1);
   double open1  = iOpen (_Symbol, PERIOD_M15, 1);
   double body   = MathAbs(close1 - open1);
   double atrSum = 0.0;
   for(int i = 1; i <= 14; i++)
      atrSum += (iHigh(_Symbol, PERIOD_M15, i) - iLow(_Symbol, PERIOD_M15, i));
   double avgRange = atrSum / 14.0;
   if(avgRange <= 0.0) return true;
   return (body >= avgRange * 0.30);
}

bool IsAwayFromKeyLevels()
{
   if(!UseKeyLevelsFilter) return true;
   double price    = iClose(_Symbol, PERIOD_M15, 1);
   double step     = 50.0;
   double modulo   = MathMod(price, step);
   double distPips = MathMin(modulo, step - modulo) / 0.10;
   if(distPips < 12.0) {
      PrintFormat("⛔ Niveau clé: %.1f pips (< 12)", distPips);
      return false;
   }
   return true;
}

bool GetXAUUSDTrend(bool isBuy)
{
   double ema20  = GetEMA_H4_Cached(hEMA20_H4);
   double ema50  = GetEMA_H4_Cached(hEMA50_H4);
   double ema200 = GetEMA_H4_Cached(hEMA200_H4);
   if(ema20 <= 0.0 || ema50 <= 0.0) return true;

   double emaDiff     = PriceToPips(_Symbol, MathAbs(ema20 - ema50));
   double bufferPrice = PipsToPrice(_Symbol, 30.0);

   bool aboveEMA200 = (ema200 <= 0.0) ||
                      ((ema20 > ema200 - bufferPrice) &&
                       (ema50 > ema200 - bufferPrice));
   bool belowEMA200 = (ema200 <= 0.0) ||
                      ((ema20 < ema200 + bufferPrice) &&
                       (ema50 < ema200 + bufferPrice));

   if(isBuy) {
      bool strongBullish = (ema20 > ema50) && aboveEMA200;
      bool lightBullish  = (ema20 > ema50) && (emaDiff > 40.0);
      return strongBullish || lightBullish;
   } else {
      bool strongBearish = (ema20 < ema50) && belowEMA200;
      bool lightBearish  = (ema20 < ema50) && (emaDiff > 40.0);
      return strongBearish || lightBearish;
   }
}

int GetHigherTFTrend()
{
   if(!UseHigherTimeframeTrend || handleEMAHigh == INVALID_HANDLE) return 0;
   if(CopyBuffer(handleEMAHigh, 0, 0, 2, emaHighBuffer) <= 0) return 0;
   if(emaHighBuffer[0] > emaHighBuffer[1]) return  1;
   if(emaHighBuffer[0] < emaHighBuffer[1]) return -1;
   return 0;
}

//========================== PATTERN M15 ==============================

bool XAUUSDPatternV2(bool isBuy)
{
   double close2 = iClose(_Symbol, PERIOD_M15, 2);
   double open2  = iOpen (_Symbol, PERIOD_M15, 2);
   double high2  = iHigh (_Symbol, PERIOD_M15, 2);
   double low2   = iLow  (_Symbol, PERIOD_M15, 2);
   double close1 = iClose(_Symbol, PERIOD_M15, 1);
   double open1  = iOpen (_Symbol, PERIOD_M15, 1);
   double high1  = iHigh (_Symbol, PERIOD_M15, 1);
   double low1   = iLow  (_Symbol, PERIOD_M15, 1);

   double body1  = MathAbs(close1 - open1);
   double range1 = (high1 - low1 > 0) ? (high1 - low1) : _Point;
   double body2  = MathAbs(close2 - open2);

   if(body1 < _Point * 5) return false;
   if(!IsCandleBodySignificant()) { Print("⛔ Pattern: corps insuffisant"); return false; }

   if(isBuy) {
      bool engulfing   = (close2 < open2) && (close1 > open1) &&
                         (close1 > open2) && (open1 < close2);
      double lowerWick = MathMin(open1, close1) - low1;
      bool pinBar      = (close1 > open1) && (lowerWick > range1 * 0.55);
      bool insideBreak = (high1 > high2) && (low1 > low2) && (body2 > body1 * 0.80);
      bool momentumBar = (close1 > open1) && (body1 > range1 * 0.60);
      if(!engulfing && !pinBar && !insideBreak && !momentumBar) {
         Print("⛔ BUY: aucun pattern M15 haussier");
         return false;
      }
   } else {
      bool engulfing   = (close2 > open2) && (close1 < open1) &&
                         (close1 < open2) && (open1 > close2);
      double upperWick = high1 - MathMax(open1, close1);
      bool pinBar      = (close1 < open1) && (upperWick > range1 * 0.55);
      bool insideBreak = (low1 < low2) && (high1 < high2) && (body2 > body1 * 0.80);
      bool momentumBar = (close1 < open1) && (body1 > range1 * 0.60);
      if(!engulfing && !pinBar && !insideBreak && !momentumBar) {
         Print("⛔ SELL: aucun pattern M15 baissier");
         return false;
      }
   }
   return true;
}

//========================== ENTRY SIGNALS ============================

bool BuySignal(double emaFastH1, double emaSlowH1, double rsiH1, double atrPips)
{
   if(!IsSpreadAcceptable())   return false;
   if(!IsNewsClear())          { Print("⛔ BUY: NEWS BLOCK");     return false; }
   if(!IsSessionAllowed())     { Print("⛔ BUY: hors session");   return false; }

   if(UseATRFilter && atrPips < AtrMinPips) {
      PrintFormat("⛔ BUY: ATR %.1f < %.1f", atrPips, AtrMinPips);
      return false;
   }

   double adxVal = GetCachedADX();
   if(EnableADXFilter) {
      if(adxVal < ADXMinStrength) { PrintFormat("⛔ BUY: ADX %.1f < %.1f", adxVal, ADXMinStrength); return false; }
      if(adxVal > ADXMaxStrength) { PrintFormat("⛔ BUY: ADX surchauffe %.1f", adxVal);             return false; }
   }

   if(UseEMA_H4) {
      if(!GetXAUUSDTrend(true)) { Print("⛔ BUY: H4 défavorable"); return false; }
      if(UseH4TrendStrength && adxVal < 25.0 && !IsH4TrendStrong()) {
         Print("⛔ BUY: H4 range + ADX faible"); return false;
      }
   }

   if(UseEMA_H1 && emaFastH1 < emaSlowH1) { Print("⛔ BUY: EMA H1 non haussières"); return false; }
   if(!IsAwayFromKeyLevels()) return false;

   int mScore = MomentumScore(true, rsiH1, adxVal);
   if(mScore < 2) { PrintFormat("⛔ BUY: momentum %d/3", mScore); return false; }

   if(UseCandleFilter && !XAUUSDPatternV2(true)) return false;

   PrintFormat("✅ BUY VALIDÉ — ADX=%.1f | RSI=%.1f | ATR=%.1f | Score=%d/3",
               adxVal, rsiH1, atrPips, mScore);
   return true;
}

bool SellSignal(double emaFastH1, double emaSlowH1, double rsiH1, double atrPips)
{
   if(!IsSpreadAcceptable())   return false;
   if(!IsNewsClear())          { Print("⛔ SELL: NEWS BLOCK");    return false; }
   if(!IsSessionAllowed())     { Print("⛔ SELL: hors session");  return false; }

   if(UseATRFilter && atrPips < AtrMinPips) {
      PrintFormat("⛔ SELL: ATR %.1f < %.1f", atrPips, AtrMinPips);
      return false;
   }

   double adxVal = GetCachedADX();
   if(EnableADXFilter) {
      if(adxVal < ADXMinStrength) { PrintFormat("⛔ SELL: ADX %.1f < %.1f", adxVal, ADXMinStrength); return false; }
      if(adxVal > ADXMaxStrength) { PrintFormat("⛔ SELL: ADX surchauffe %.1f", adxVal);             return false; }
   }

   if(UseEMA_H4) {
      if(!GetXAUUSDTrend(false)) { Print("⛔ SELL: H4 défavorable"); return false; }
      if(UseH4TrendStrength && adxVal < 25.0 && !IsH4TrendStrong()) {
         Print("⛔ SELL: H4 range + ADX faible"); return false;
      }
   }

   if(UseEMA_H1 && emaFastH1 > emaSlowH1) { Print("⛔ SELL: EMA H1 non baissières"); return false; }
   if(!IsAwayFromKeyLevels()) return false;

   int mScore = MomentumScore(false, rsiH1, adxVal);
   if(mScore < 2) { PrintFormat("⛔ SELL: momentum %d/3", mScore); return false; }

   if(UseCandleFilter && !XAUUSDPatternV2(false)) return false;

   PrintFormat("✅ SELL VALIDÉ — ADX=%.1f | RSI=%.1f | ATR=%.1f | Score=%d/3",
               adxVal, rsiH1, atrPips, mScore);
   return true;
}

//========================== TP DYNAMIQUE =============================

int AdjustTP2(ENUM_POSITION_TYPE type)
{
   if(!UseDynamicTP) return TakeProfitPips2;

   double adx      = GetADX_H1_Main();
   double adxSlope = GetADXSlope_H1();
   double atrPct   = GetATRPercentile_H1();

   double multRegime;
   if     (adx < 18.0) multRegime = 0.90;
   else if(adx < 25.0) multRegime = 1.05;
   else if(adx < 35.0) multRegime = 1.25;
   else                multRegime = 1.45;

   double multMomentum = 1.0;
   if     (adxSlope >  0.8)  multMomentum += 0.10;
   else if(adxSlope < -0.5)  multMomentum -= 0.10;

   double multATR = 1.0;
   if     (atrPct > 1.40) multATR += 0.18;
   else if(atrPct < 0.70) multATR -= 0.12;

   double multDir   = (type == POSITION_TYPE_BUY) ? 1.0 : SellTPReduction;
   double multFinal = multRegime * multMomentum * multATR * multDir;

   double R        = (double)StopLossPips;
   double tpMin    = 2.0 * R;
   double tpMax    = 4.0 * R;
   double multNorm = MathMax(0.0, MathMin(1.0, (multFinal - 0.70) / (1.90 - 0.70)));
   int    tp       = (int)MathRound(tpMin + multNorm * (tpMax - tpMin));

   PrintFormat("📈[TP_DYN] %s | ADX=%.1f Slope=%.2f | ATR%%=%.2f | M=%.2f | TP=%d (%.1fR)",
               (type == POSITION_TYPE_BUY ? "BUY" : "SELL"),
               adx, adxSlope, atrPct, multFinal, tp, tp / R);
   return tp;
}

//========================== LOT & SL/TP ==============================

double CalculateLotSize(int sl_pips)
{
   double volume_step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double min_lot     = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double max_lot     = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);

   if(FixedLot > 0.0) {
      double lot   = MathMax(min_lot, MathMin(FixedLot, max_lot));
      double steps = MathFloor(lot / volume_step + 1e-8);
      return NormalizeDouble(steps * volume_step, 2);
   }

   double balance   = AccountInfoDouble(ACCOUNT_BALANCE);
   double riskMoney = balance * RiskPercent / 100.0;
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickValue <= 0.0 || tickSize <= 0.0) return NormalizeDouble(min_lot, 2);

   double lossPerLot = (sl_pips * SymbolInfoDouble(_Symbol, SYMBOL_POINT)
                        * PointsPerPip()) * (tickValue / tickSize);
   if(lossPerLot <= 0.0) return NormalizeDouble(min_lot, 2);

   double rawLot = riskMoney / lossPerLot;
   double steps  = MathFloor(rawLot / volume_step + 1e-8);
   double lot    = MathMax(min_lot, MathMin(steps * volume_step, max_lot));
   return NormalizeDouble(lot, 2);
}

void BuildSLTPPrices(bool isBuy, double entryPrice, int sl_pips, int tp_pips,
                     double &slPrice, double &tpPrice)
{
   double slDelta = PipsToPrice(_Symbol, (double)sl_pips);
   double tpDelta = PipsToPrice(_Symbol, (double)tp_pips);
   int    digits  = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   if(isBuy) {
      slPrice = NormalizeDouble(entryPrice - slDelta, digits);
      tpPrice = NormalizeDouble(entryPrice + tpDelta, digits);
   } else {
      slPrice = NormalizeDouble(entryPrice + slDelta, digits);
      tpPrice = NormalizeDouble(entryPrice - tpDelta, digits);
   }
}

//========================== OPEN / CLOSE TRADES ======================

bool OpenBuy(double lot, double slPrice, double tpPrice)
{
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(Slippage);
   bool ok = trade.Buy(lot, _Symbol, 0.0, slPrice, tpPrice, "RAY BOT v4.2");
   if(ok)  PrintFormat("✅ BUY | lot=%.2f SL=%.2f TP=%.2f", lot, slPrice, tpPrice);
   else    PrintFormat("❌ BUY FAILED err=%d", GetLastError());
   return ok;
}

bool OpenSell(double lot, double slPrice, double tpPrice)
{
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(Slippage);
   bool ok = trade.Sell(lot, _Symbol, 0.0, slPrice, tpPrice, "RAY BOT v4.2");
   if(ok)  PrintFormat("✅ SELL | lot=%.2f SL=%.2f TP=%.2f", lot, slPrice, tpPrice);
   else    PrintFormat("❌ SELL FAILED err=%d", GetLastError());
   return ok;
}

bool PartialCloseByTicket(ulong ticket, double volume)
{
   bool ok = trade.PositionClosePartial(ticket, volume);
   if(!ok) PrintFormat("❌ Partial close FAILED ticket=%I64u err=%d", ticket, GetLastError());
   else    PrintFormat("✅ Partial close OK ticket=%I64u vol=%.2f", ticket, volume);
   return ok;
}

bool ModifySLTPWithRetry(ulong ticket, double newSL, double newTP, int retries)
{
   trade.SetAsyncMode(false);
   for(int k = 0; k < retries; ++k) {
      if(!PositionSelectByTicket(ticket)) return false;
      double curSL = PositionGetDouble(POSITION_SL);
      double curTP = PositionGetDouble(POSITION_TP);
      bool slSame = (newSL <= 0.0) || (MathAbs(curSL - newSL) < _Point);
      bool tpSame = (newTP <= 0.0) || (MathAbs(curTP - newTP) < _Point);
      if(slSame && tpSame) return true;
      if(trade.PositionModify(ticket, newSL, newTP)) return true;
      PrintFormat("⏳ Retry %d/%d ticket=%I64u ret=%u",
                  k+1, retries, ticket, trade.ResultRetcode());
   }
   return false;
}

//========================== PURGE TP1 TICKETS ========================

void PurgeClosedTickets()
{
   int n = ArraySize(g_tp1DoneTickets);
   if(n == 0) return;
   ulong alive[];
   ArrayResize(alive, 0);
   for(int i = 0; i < n; i++)
      if(PositionSelectByTicket(g_tp1DoneTickets[i])) {
         int sz = ArraySize(alive);
         ArrayResize(alive, sz + 1);
         alive[sz] = g_tp1DoneTickets[i];
      }
   ArrayCopy(g_tp1DoneTickets, alive);
   ArrayResize(g_tp1DoneTickets, ArraySize(alive));
}

//========================== TRADE OUTCOME LOG (v4.2) =================

void TriggerExcelReport()
{
   int handle = FileOpen("excel_refresh_trigger.txt",
                         FILE_WRITE|FILE_ANSI|FILE_SHARE_READ);
   if(handle != INVALID_HANDLE) {
      FileWrite(handle, TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES));
      FileClose(handle);
   }
}

void LogTradeOutcome(ulong ticket)
{
   if(!HistoryDealSelect(ticket)) return;

   double closePrice  = HistoryDealGetDouble(ticket, DEAL_PRICE);
   double profit      = HistoryDealGetDouble(ticket, DEAL_PROFIT);
   double volume      = HistoryDealGetDouble(ticket, DEAL_VOLUME);
   double commission  = HistoryDealGetDouble(ticket, DEAL_COMMISSION);
   double swap        = HistoryDealGetDouble(ticket, DEAL_SWAP);
   datetime closeTime = (datetime)HistoryDealGetInteger(ticket, DEAL_TIME);
   long   positionId  = HistoryDealGetInteger(ticket, DEAL_POSITION_ID);

   // ✅ FIX v4.2 : lire direction ET prix depuis le deal d'OUVERTURE
   // Le deal de fermeture a toujours le type opposé (BUY ferme un SELL et inversement)
   double entryPrice   = closePrice;
   long   openDealType = DEAL_TYPE_BUY;  // fallback
   if(HistorySelectByPosition(positionId)) {
      int total = HistoryDealsTotal();
      for(int i = 0; i < total; i++) {
         ulong dTicket = HistoryDealGetTicket(i);
         if(HistoryDealGetInteger(dTicket, DEAL_ENTRY)       == DEAL_ENTRY_IN &&
            HistoryDealGetInteger(dTicket, DEAL_POSITION_ID) == positionId) {
            entryPrice   = HistoryDealGetDouble(dTicket, DEAL_PRICE);
            openDealType = HistoryDealGetInteger(dTicket, DEAL_TYPE);  // ✅ direction réelle
            break;
         }
      }
   }

   // ✅ FIX v4.2 : delta basé sur la direction d'OUVERTURE (pas de fermeture)
   double rawDelta = (openDealType == DEAL_TYPE_BUY)
                     ? closePrice - entryPrice   // BUY  : profit si prix monte
                     : entryPrice - closePrice;  // SELL : profit si prix baisse

   double profitPips = PriceToPips(_Symbol, rawDelta);  // ✅ cohérent avec reste du code
   double slDistance = (double)StopLossPips;
   double rr         = (slDistance > 0.0) ? profitPips / slDistance : 0.0;

   double netUSD  = profit + commission + swap;
   string result  = (netUSD >= 0.0) ? "WIN" : "LOSS";
   string typeStr = (openDealType == DEAL_TYPE_BUY) ? "BUY" : "SELL";  // ✅ FIX

   string filename = "XAUUSD_trades_" +
                     TimeToString(closeTime, TIME_DATE) + ".csv";
   int handle = FileOpen(filename,
                FILE_WRITE|FILE_READ|FILE_CSV|FILE_ANSI|FILE_SHARE_READ, ',');
   if(handle == INVALID_HANDLE) return;

   FileSeek(handle, 0, SEEK_END);
   if(FileTell(handle) == 0)
      FileWrite(handle,
         "CloseTime","Type","Volume","EntryPrice","ClosePrice",
         "SL_Pips","Profit_Pips","RR","Profit_USD","Commission",
         "Swap","Net_USD","Result","Comment");

   FileWrite(handle,
      TimeToString(closeTime, TIME_DATE|TIME_MINUTES),
      typeStr,
      DoubleToString(volume,     2),
      DoubleToString(entryPrice, 2),
      DoubleToString(closePrice, 2),
      IntegerToString((int)slDistance),
      DoubleToString(profitPips, 1),
      DoubleToString(rr,         2),
      DoubleToString(profit,     2),
      DoubleToString(commission, 2),
      DoubleToString(swap,       2),
      DoubleToString(netUSD,     2),
      result,
      HistoryDealGetString(ticket, DEAL_COMMENT));
   FileClose(handle);

   PrintFormat("📊 %s | Entry=%.2f Close=%.2f | Pips=%.1f | R:R=%.2f | Net=%.2f$ | %s",
               typeStr, entryPrice, closePrice, profitPips, rr, netUSD, result);

   TriggerExcelReport();

   if(result == "LOSS") consecutiveLosses++;
   else                 consecutiveLosses = 0;
}

void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest     &request,
                        const MqlTradeResult      &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;
   if(HistoryDealSelect(trans.deal)) {
      long entry = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
      if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_INOUT)
         LogTradeOutcome(trans.deal);
   }
}

//=====================================================================
 
double GetCandleBodyRef(bool isBuy, int lookback = 3)
{
   double result = 0.0;
   if(isBuy)
   {
      // Pour BUY : on cherche le plus bas des corps récents
      // Corps bas = MathMin(open, close) de chaque bougie
      result = DBL_MAX;
      for(int i = 1; i <= lookback; i++)
      {
         double bodyLow = MathMin(
            iOpen(_Symbol, PERIOD_M15, i),
            iClose(_Symbol, PERIOD_M15, i)
         );
         result = MathMin(result, bodyLow);
      }
   }
   else
   {
      // Pour SELL : on cherche le plus haut des corps récents
      result = 0.0;
      for(int i = 1; i <= lookback; i++)
      {
         double bodyHigh = MathMax(
            iOpen(_Symbol, PERIOD_M15, i),
            iClose(_Symbol, PERIOD_M15, i)
         );
         result = MathMax(result, bodyHigh);
      }
   }
   return result;
}

//=====================================================================
 
double GetAdaptiveTrailDistance(double profitPips, double R,
                                double atrH1Pips, bool isRunner)
{
   double multATR;
 
   if(isRunner)
   {
      if     (profitPips < 2.0 * R) multATR = 0.8;
      else if(profitPips < 3.0 * R) multATR = 1.0;
      else if(profitPips < 5.0 * R) multATR = 1.4;
      else if(profitPips < 8.0 * R) multATR = 2.0;
      else                           multATR = 2.8;
   }
   else
   {
      if     (profitPips < 2.0 * R) multATR = 0.6;
      else if(profitPips < 3.0 * R) multATR = 0.8;
      else if(profitPips < 5.0 * R) multATR = 1.0;
      else if(profitPips < 8.0 * R) multATR = 1.2;
      else                           multATR = 1.4;
   }
 
   // Distance basée sur ATR (suit la volatilité)
   double trailPips = atrH1Pips * multATR;
 
   // Contraintes min/max
   double minPips = R * 0.4;  // jamais plus serré que 40% du SL
   double maxPips = R * 3.0;  // jamais plus large que 3R
   trailPips = MathMax(minPips, MathMin(maxPips, trailPips));
 
   return PipsToPrice(_Symbol, trailPips);
}

//========================== MANAGE POSITIONS — VERSION EXPERT ========
 
void ManageOpenPositions()
{
   int total = PositionsTotal();
   if(total <= 0) return;
 
   // Purge périodique des tickets fermés
   static datetime lastPurge = 0;
   if(TimeCurrent() - lastPurge >= 300)
   {
      PurgeClosedTickets();
      lastPurge = TimeCurrent();
   }
 
   double bid      = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask      = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double atrH1Pip = GetATR_H1_Pips();  // ATR H1 en pips
 
   // Niveau minimum de distance SL imposé par le broker
   double stopsLevel = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   double minSLDist  = stopsLevel * 1.5;
 
   // Identifier le runner = position la plus profitable en R
   ulong  runnerTicket = 0;
   double bestRR       = -999.0;
   for(int i = 0; i < total; i++)
   {
      ulong t = PositionGetTicket(i);
      if(!PositionSelectByTicket(t)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != MagicNumber) continue;
      ENUM_POSITION_TYPE tp = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double op = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl = PositionGetDouble(POSITION_SL);
      double px = (tp == POSITION_TYPE_BUY) ? bid : ask;
      double pp = (tp == POSITION_TYPE_BUY)
         ? PriceToPips(_Symbol, px - op)
         : PriceToPips(_Symbol, op - px);
      double slDist = (sl != 0.0) ? PriceToPips(_Symbol, MathAbs(op - sl)) : StopLossPips;
      double R = MathMax(slDist, (double)StopLossPips);
      double rr = (R > 0) ? pp / R : 0;
      if(rr > bestRR) { bestRR = rr; runnerTicket = t; }
   }
 
   // Traitement de chaque position
   for(int i = total - 1; i >= 0; --i)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != MagicNumber) continue;
 
      ENUM_POSITION_TYPE type =
         (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      bool isBuy   = (type == POSITION_TYPE_BUY);
      bool isRunner = (ticket == runnerTicket);
 
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double curSL     = PositionGetDouble(POSITION_SL);
      double curTP     = PositionGetDouble(POSITION_TP);
      double volume    = PositionGetDouble(POSITION_VOLUME);
      double px        = isBuy ? bid : ask;
 
      double profitPips = isBuy
         ? PriceToPips(_Symbol, px - openPrice)
         : PriceToPips(_Symbol, openPrice - px);
 
      double slDist = (curSL != 0.0)
         ? PriceToPips(_Symbol, MathAbs(openPrice - curSL)) : 0.0;
      double R = MathMax(slDist, (double)StopLossPips);
      if(R <= 0.0) continue;
 
      // ============================================================
      // SORTIE NY — Fermeture obligatoire à 20h10 GMT
      // ============================================================
      MqlDateTime tmNow;
      TimeToStruct(TimeCurrent(), tmNow);
      if(tmNow.hour * 60 + tmNow.min >= 20 * 60 + 10)
      {
         PrintFormat("Fermeture NY | ticket=%I64u | profit=%.1fpips",
                     ticket, profitPips);
         trade.PositionClose(ticket);
         continue;
      }
 
      if(profitPips <= 0.0) continue;
 
      // ============================================================
      // RÉFÉRENCE ANTI-MÈCHE
      // Utilise le corps des 3 dernières bougies M15
      // pour filtrer les micro-mèches instantanées
      // ============================================================
      double bodyRef = GetCandleBodyRef(isBuy, 3);
 
      // ============================================================
      // DISTANCE ADAPTIVE (ATR + profit progressif)
      // ============================================================
      double trailDist = GetAdaptiveTrailDistance(
         profitPips, R, atrH1Pip, isRunner);
 
      // Respecter le niveau minimum broker
      trailDist = MathMax(trailDist, minSLDist);
 
      // ============================================================
      // TRACK A — POSITION NORMALE (protection rapide)
      // ============================================================
      if(!isRunner)
      {
         // Phase 0 — TP1 partiel 50% à 1.5R
         bool tp1Done = false;
         for(int k = 0; k < ArraySize(g_tp1DoneTickets); k++)
            if(g_tp1DoneTickets[k] == ticket) { tp1Done = true; break; }
 
         if(!tp1Done && profitPips >= 1.5 * R)
         {
            double vs  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
            int    ld  = (vs < 0.1) ? 3 : (vs < 1.0) ? 2 : 0;
            double pv  = NormalizeDouble(volume * 0.5, ld);
            double mv  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
            if(pv >= mv && PartialCloseByTicket(ticket, pv))
            {
               int sz = ArraySize(g_tp1DoneTickets);
               ArrayResize(g_tp1DoneTickets, sz + 1);
               g_tp1DoneTickets[sz] = ticket;
               continue;
            }
         }
 
         // Phase 1 — Breakeven à 1R
         if(profitPips >= 1.0 * R)
         {
            double beDist = MathMax(PipsToPrice(_Symbol, 3.0), minSLDist);
            double newSL  = isBuy
               ? openPrice + beDist
               : openPrice - beDist;
            bool improve = isBuy ? newSL > curSL : newSL < curSL;
            if(improve)
               ModifySLTPWithRetry(ticket, newSL, curTP, MaxModifyRetries);
         }
 
         // Phase 2 — Trailing serré basé sur CORPS anti-mèche
         if(profitPips >= 2.0 * R && EnableProfitRun)
         {
            // SL = corps récent - distance adaptive
            double newSL = isBuy
               ? bodyRef - trailDist
               : bodyRef + trailDist;
 
            // Forcer au moins breakeven + 5 pips
            double minSL = isBuy
               ? openPrice + PipsToPrice(_Symbol, 5.0)
               : openPrice - PipsToPrice(_Symbol, 5.0);
            newSL = isBuy
               ? MathMax(newSL, minSL)
               : MathMin(newSL, minSL);
 
            // N'améliore que si le nouveau SL est meilleur
            // Mouvement minimum = 5 pips pour éviter le noise
            bool improve = isBuy
               ? newSL > curSL + PipsToPrice(_Symbol, 5.0)
               : newSL < curSL - PipsToPrice(_Symbol, 5.0);
 
            if(improve)
            {
               ModifySLTPWithRetry(ticket, newSL, curTP, MaxModifyRetries);
               PrintFormat("TRAIL NORMAL | ticket=%I64u | profit=%.1fR | SL→%.2f (body=%.2f dist=%.0fpips)",
                  ticket, profitPips/R, newSL, bodyRef,
                  PriceToPips(_Symbol, trailDist));
            }
         }
      }
 
      // ============================================================
      // TRACK B — RUNNER (protection douce, capture max)
      // ============================================================
      else
      {
         // Breakeven doux à 1.5R (pas à 1R comme normale)
         if(profitPips >= 1.5 * R)
         {
            double beDist = MathMax(PipsToPrice(_Symbol, 2.0), minSLDist);
            double newSL  = isBuy
               ? openPrice + beDist
               : openPrice - beDist;
            bool improve = isBuy ? newSL > curSL : newSL < curSL;
            if(improve)
               ModifySLTPWithRetry(ticket, newSL, 0, MaxModifyRetries);
         }
 
         // Trailing runner basé sur CORPS anti-mèche
         if(profitPips >= 2.0 * R && EnableProfitRun)
         {
            // Pour le runner : SL basé sur le corps + distance plus large
            double newSL = isBuy
               ? bodyRef - trailDist
               : bodyRef + trailDist;
 
            // Runner : protéger au moins 30% du profit
            double protectTarget = profitPips * 0.30;
            double minProtectSL  = isBuy
               ? openPrice + PipsToPrice(_Symbol, protectTarget)
               : openPrice - PipsToPrice(_Symbol, protectTarget);
            newSL = isBuy
               ? MathMax(newSL, minProtectSL)
               : MathMin(newSL, minProtectSL);
 
            // Vérifier le niveau minimum broker
            newSL = isBuy
               ? MathMax(newSL, px - trailDist)
               : MathMin(newSL, px + trailDist);
 
            // Mouvement minimum = 8 pips (runner moins sensible)
            bool improve = isBuy
               ? newSL > curSL + PipsToPrice(_Symbol, 8.0)
               : newSL < curSL - PipsToPrice(_Symbol, 8.0);
 
            if(improve)
            {
               ModifySLTPWithRetry(ticket, newSL, 0, MaxModifyRetries);
               PrintFormat("TRAIL RUNNER | ticket=%I64u | profit=%.1fR | SL→%.2f | body=%.2f | dist=%.0fpips | prot30pct=%.0fpips",
                  ticket, profitPips/R, newSL, bodyRef,
                  PriceToPips(_Symbol, trailDist),
                  PriceToPips(_Symbol, MathAbs(newSL - openPrice)));
            }
         }
 
         // Verrouillage progressif si le runner devient très profitable
         // Paliers de protection garantis
         if(profitPips >= 5.0 * R)
         {
            // Garantir 2R minimum protégé
            double lockSL = isBuy
               ? openPrice + PipsToPrice(_Symbol, 2.0 * R)
               : openPrice - PipsToPrice(_Symbol, 2.0 * R);
            bool improve = isBuy ? lockSL > curSL : lockSL < curSL;
            if(improve)
               ModifySLTPWithRetry(ticket, lockSL, 0, MaxModifyRetries);
         }
         if(profitPips >= 8.0 * R)
         {
            // Garantir 4R minimum protégé
            double lockSL = isBuy
               ? openPrice + PipsToPrice(_Symbol, 4.0 * R)
               : openPrice - PipsToPrice(_Symbol, 4.0 * R);
            bool improve = isBuy ? lockSL > curSL : lockSL < curSL;
            if(improve)
               ModifySLTPWithRetry(ticket, lockSL, 0, MaxModifyRetries);
         }
      }
   }
}

//========================== DEBUG ====================================

void DebugADX_RSIWindows(double rsiH1)
{
   double adx    = GetADX_H1_Value();
   double minBuy = RsiBuyMin  + (adx > 25.0 ? -5.0 : 0.0);
   double maxBuy = RsiBuyMax  + (adx > 25.0 ?  5.0 : 0.0);
   double minSel = RsiSellMin + (adx > 25.0 ? -5.0 : 0.0);
   double maxSel = RsiSellMax + (adx > 25.0 ?  5.0 : 0.0);
   PrintFormat("🧪 ADX=%.1f | RSI=%.1f | BUY[%.1f..%.1f] SELL[%.1f..%.1f]%s",
               adx, rsiH1, minBuy, maxBuy, minSel, maxSel,
               adx > 25.0 ? " (dyn)" : "");
}

//========================== HISTORY UTILS ============================

void UpdateProfitHistory(double profit)
{
   profitHistory[profitIndex] = profit;
   profitIndex++;
   if(profitIndex >= ArraySize(profitHistory)) {
      profitIndex = 0; profitBufferFull = true;
   }
}

double GetAverageProfit()
{
   int count = profitBufferFull ? ArraySize(profitHistory) : profitIndex;
   if(count == 0) return 0.0;
   double s = 0.0;
   for(int i = 0; i < count; i++) s += profitHistory[i];
   return s / count;
}

//========================== OnInit ===================================

int OnInit()
{
   handleFastEMA = iMA(_Symbol, _Period, EmaFastPeriod, 0, MODE_EMA, PRICE_CLOSE);
   handleSlowEMA = iMA(_Symbol, _Period, EmaSlowPeriod, 0, MODE_EMA, PRICE_CLOSE);
   handleRSI     = iRSI(_Symbol, _Period, RsiPeriod, PRICE_CLOSE);
   handleATR     = iATR(_Symbol, _Period, 14);
   handleEMAHigh = iMA(_Symbol, PERIOD_H4, EMAHigherPeriod, 0, MODE_EMA, PRICE_CLOSE);
   handleADX     = iADX(_Symbol, _Period, ADXPeriod);

   hADX_H1        = iADX(_Symbol, PERIOD_H1, ADXPeriod);
   hATR_H1        = iATR(_Symbol, PERIOD_H1, 14);
   g_macdH1Handle = iMACD(_Symbol, PERIOD_H1, 12, 26, 9, PRICE_CLOSE);
   g_stoH1Handle  = iStochastic(_Symbol, PERIOD_H1, 5, 3, 3, MODE_SMA, STO_LOWHIGH);

   hEMA20_H4  = iMA(_Symbol, PERIOD_H4, 20,  0, MODE_EMA, PRICE_CLOSE);
   hEMA50_H4  = iMA(_Symbol, PERIOD_H4, 50,  0, MODE_EMA, PRICE_CLOSE);
   hEMA200_H4 = iMA(_Symbol, PERIOD_H4, 200, 0, MODE_EMA, PRICE_CLOSE);

   if(handleFastEMA  == INVALID_HANDLE || handleSlowEMA == INVALID_HANDLE ||
      handleRSI      == INVALID_HANDLE || handleATR     == INVALID_HANDLE ||
      handleEMAHigh  == INVALID_HANDLE || handleADX     == INVALID_HANDLE ||
      hADX_H1        == INVALID_HANDLE || hATR_H1       == INVALID_HANDLE ||
      g_macdH1Handle == INVALID_HANDLE || g_stoH1Handle == INVALID_HANDLE ||
      hEMA20_H4      == INVALID_HANDLE || hEMA50_H4     == INVALID_HANDLE ||
      hEMA200_H4     == INVALID_HANDLE)
   {
      Print("❌ CRITIQUE: un ou plusieurs handles invalides à l'init");
      return INIT_FAILED;
   }

   ArraySetAsSeries(adxBuffer,     true);
   ArraySetAsSeries(emaFastBuffer, true);
   ArraySetAsSeries(emaSlowBuffer, true);
   ArraySetAsSeries(rsiBuffer,     true);
   ArraySetAsSeries(atrBuffer,     true);
   ArraySetAsSeries(emaHighBuffer, true);

   ArrayResize(g_tp1DoneTickets, 0);

   EventSetTimer(1);
   PrintFormat("✅ RAY BOT v4.2 XAUUSD | TF=%s | MaxTrades/j=%d | SL=%dpips",
               EnumToString(_Period), MaxDailyTrades, StopLossPips);
   return INIT_SUCCEEDED;
}

//========================== OnDeinit =================================

void OnDeinit(const int reason)
{
   EventKillTimer();

   int handles[] = {
      handleFastEMA, handleSlowEMA, handleRSI, handleATR,
      handleEMAHigh, handleADX,
      hADX_H1, hATR_H1,
      g_macdH1Handle, g_stoH1Handle,
      hEMA20_H4, hEMA50_H4, hEMA200_H4
   };
   for(int i = 0; i < ArraySize(handles); i++)
      if(handles[i] != INVALID_HANDLE) IndicatorRelease(handles[i]);

   PrintFormat("🛑 OnDeinit: %d handles libérés", ArraySize(handles));
}

//========================== OnTimer ==================================

void OnTimer()
{
   static datetime lastLog = 0;
   if(TimeCurrent() - lastLog >= 10) {
      PrintFormat("⏱ Heartbeat | positions=%d | trades/j=%d/%d",
                  CountBotPositions(), tradesToday, MaxDailyTrades);
      lastLog = TimeCurrent();
   }
   ManageOpenPositions();
}

//========================== OnTick ===================================

void OnTick()
{
   if(Bars(_Symbol, PERIOD_CURRENT) < 100 || Bars(_Symbol, PERIOD_H1) < 100) return;
   if(handleFastEMA == INVALID_HANDLE ||
      handleSlowEMA == INVALID_HANDLE ||
      handleRSI     == INVALID_HANDLE) return;

   if(CopyBuffer(handleFastEMA, 0, 0, 3, emaFastBuffer) < 0) return;
   if(CopyBuffer(handleSlowEMA, 0, 0, 3, emaSlowBuffer) < 0) return;
   if(CopyBuffer(handleRSI,     0, 0, 2, rsiBuffer)     < 0) return;

   double emaFast = emaFastBuffer[1];
   double emaSlow = emaSlowBuffer[1];
   double rsiVal  = rsiBuffer[1];

   static datetime lastDebug = 0;
   if(TimeCurrent() - lastDebug >= 30) {
      DebugADX_RSIWindows(rsiVal);
      lastDebug = TimeCurrent();
   }

   MqlDateTime dtNow;
   TimeToStruct(TimeCurrent(), dtNow);
   if(dtNow.day != lastDay) {
      tradesToday       = 0;
      consecutiveLosses = 0;
      lastDay           = dtNow.day;
      PrintFormat("📅 Reset journalier | %02d/%02d/%04d",
                  dtNow.day, dtNow.mon, dtNow.year);
   }

   if(IsNewsTime())                               return;
   RequestNewsCheck();
   if(!IsNewsClear())                             return;
   if(tradesToday       >= MaxDailyTrades)        return;
   if(consecutiveLosses >= MaxConsecutiveLosses)  return;
   if(CountBotPositions() >= MaxOpenPositions)    return;

   if(!PassesATRVolatilityFilter()) return;
   if(!PassesADXFilter())           return;

   double atrPips = GetATRinPips();

   bool buyOk  = BuySignal(emaFast, emaSlow, rsiVal, atrPips);
   bool sellOk = SellSignal(emaFast, emaSlow, rsiVal, atrPips);

   if(buyOk)
      ExportSignalLog("BUY",  GetCachedADX(), rsiVal, atrPips, true);
   else if(sellOk)
      ExportSignalLog("SELL", GetCachedADX(), rsiVal, atrPips, true);
   else {
      static datetime lastRejectLog = 0;
      if(TimeCurrent() - lastRejectLog >= 60) {
         ExportSignalLog("--", GetCachedADX(), rsiVal, atrPips, false);
         lastRejectLog = TimeCurrent();
      }
   }

   int higherTrend = GetHigherTFTrend();
   if(UseHigherTimeframeTrend) {
      if(higherTrend ==  1) sellOk = false;
      if(higherTrend == -1) buyOk  = false;
   }

   if(!buyOk && !sellOk) return;

   // ✅ FIX v4.2 : Anti-doublon bougie M15
   // 1 seul trade autorisé par bougie — bloque les positions parasites simultanées
   static datetime lastTradeBar = 0;
   datetime currentBar = iTime(_Symbol, PERIOD_M15, 0);
   if(currentBar == lastTradeBar) {
      Print("⛔ Anti-doublon: trade déjà ouvert sur cette bougie M15");
      return;
   }

   int slPips = StopLossPips;
   if(UseATRStopLoss) {
      double atrPrice = GetATR_TF(_Symbol, ATRStopTF, ATRStopPeriod);
      if(atrPrice > 0.0)
         slPips = (int)MathMax(30, MathRound(PriceToPips(_Symbol,
                               atrPrice * ATRStopMult)));
   }

   double lot = CalculateLotSize(slPips);
   if(lot < SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN)) return;

   double ask_p = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid_p = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   if(buyOk)
   {
      int    tpPips = AdjustTP2(POSITION_TYPE_BUY);
      double slp, tpp;
      BuildSLTPPrices(true, ask_p, slPips, tpPips, slp, tpp);
      if(OpenBuy(lot, slp, tpp)) {
         tradesToday++;
         lastTradeBar = currentBar;  // ✅ verrou anti-doublon
         PrintFormat("✅[TRADE] BUY | Lot=%.2f | SL=%d | TP=%d (%.1fR)",
                     lot, slPips, tpPips, (double)tpPips / slPips);
      }
   }
   else if(sellOk)
   {
      int    tpPips = AdjustTP2(POSITION_TYPE_SELL);
      double slp, tpp;
      BuildSLTPPrices(false, bid_p, slPips, tpPips, slp, tpp);
      if(OpenSell(lot, slp, tpp)) {
         tradesToday++;
         lastTradeBar = currentBar;  // ✅ verrou anti-doublon
         PrintFormat("✅[TRADE] SELL | Lot=%.2f | SL=%d | TP=%d (%.1fR)",
                     lot, slPips, tpPips, (double)tpPips / slPips);
      }
   }
}