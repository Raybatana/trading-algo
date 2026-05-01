//+------------------------------------------------------------------+
//|   RAY BOT v4.3-C — XAUUSD M15 — BACKTEST SMC STOP HUNT SEUL   |
//|                                                                  |
//|   Base : v4.2 (toutes corrections intégrées)                    |
//|                                                                  |
//|   v4.3-C — Test isolé Stop Hunt (SMC_Mode = 3) :               |
//|   - DetectBullishStopHunt() :                                    |
//|     Prix perce un plus bas H1 récent puis ferme au-dessus        |
//|     = institutions ont chassé les SL BUY → retournement haussier |
//|     Conditions : pierce + close above + mèche basse >= 40%      |
//|   - DetectBearishStopHunt() :                                    |
//|     Prix perce un plus haut H1 récent puis ferme en-dessous      |
//|     = institutions ont chassé les SL SELL → retournement baissier|
//|   - SMC_Blocking = false → logger sans bloquer (stats pures)    |
//|   - SMC_Blocking = true  → bloquer si stop hunt absent           |
//|   - SMC score loggé dans CSV pour comparaison Excel              |
//|                                                                  |
//|   Comparaison cible :                                            |
//|   v4.3-A Liquidité : Net +$685 | PF 1.52 | Sharpe 8.10         |
//|   v4.3-B FVG       : Net +$442 | PF 1.32 | Sharpe 5.70         |
//|   v4.3-C Stop Hunt : ?                                           |
//+------------------------------------------------------------------+
#property strict
#include <Trade\Trade.mqh>
CTrade trade;

//========================== INPUTS ==================================

input double RiskPercent             = 1.0;
input double FixedLot                = 0.02;
input bool   EnableSessionFilter     = true;
input string AllowedSessions         = "07:00-11:30;13:30-20:00";
input int    StopLossPips            = 80;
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

// ✅ v4.3-C — SMC STOP HUNT SEUL
// SMC_Mode = 3 : DetectBullishStopHunt / DetectBearishStopHunt
// SMC_Blocking = false : logger sans bloquer (stats pures pour Excel)
// SMC_Blocking = true  : bloquer si stop hunt absent
// SMC_SHLookback  : combien de bougies H1 pour trouver le plus bas/haut récent
// SMC_SHWickRatio : ratio mèche minimum / range total (ex: 0.40 = 40%)
// SMC_SHMinPips   : taille minimum de la mèche stop hunt en pips
input int    SMC_Mode                = 3;
input bool   SMC_Blocking            = false;
input int    SMC_SHLookback          = 20;
input double SMC_SHWickRatio         = 0.40;
input double SMC_SHMinPips           = 8.0;

//========================== VARIABLES GLOBALES =======================

int handleFastEMA=INVALID_HANDLE, handleSlowEMA=INVALID_HANDLE;
int handleRSI=INVALID_HANDLE, handleATR=INVALID_HANDLE;
int handleEMAHigh=INVALID_HANDLE, handleADX=INVALID_HANDLE;
int hADX_H1=INVALID_HANDLE, hATR_H1=INVALID_HANDLE;
int g_macdH1Handle=INVALID_HANDLE, g_stoH1Handle=INVALID_HANDLE;
int hEMA20_H4=INVALID_HANDLE, hEMA50_H4=INVALID_HANDLE, hEMA200_H4=INVALID_HANDLE;
 
double adxBuffer[], emaFastBuffer[], emaSlowBuffer[];
double rsiBuffer[], atrBuffer[], emaHighBuffer[];
 
int    tradesToday=0, lastDay=-1, consecutiveLosses=0;
ulong  g_tp1DoneTickets[];
double profitHistory[20];
int    profitIndex=0;
bool   profitBufferFull=false;
 
// ✅ NOUVEAU v4.5 — Score SMC du dernier signal validé
// Stocké ici car LogTradeOutcome() est appelé APRÈS la fermeture
// du trade, pas au moment de l'entrée
// → Permet de lier le score SMC d'entrée à chaque trade fermé
int g_lastSMCScore = 0;

double g_lastOB_SL_Price = 0.0;
#define SL_FLOOR_PIPS  22
#define SL_CAP_PIPS    60
#define OB_SL_MAX_PIPS 55

//========================== FORWARD DECLARATIONS =====================
void ManageOpenPositions();
int  AdjustTP2(ENUM_POSITION_TYPE type);
void PurgeClosedTickets();
void LogTradeOutcome(ulong ticket);
void TriggerExcelReport();
bool DetectBullishStopHunt();
bool DetectBearishStopHunt();
bool EvaluateSMC(bool isBuy, int &smcScore);

// Dans ton bloc FORWARD DECLARATIONS, ajouter :
string GetMarketRegimeLabel();
string GetSessionLabel();
string GetTrendBiasLabel(bool isBuy);
string GetSMCLabel();
string BuildTradeComment(bool isBuy, int slPips, int tpPips);

//========================== UTILITAIRES ==============================

double PipsToPrice(const string symbol, const double pips)
{
   if(StringFind(symbol,"XAUUSD")>=0) return pips*0.10;
   if(StringFind(symbol,"JPY")>=0)    return pips*0.01;
   return pips*0.0001;
}

double PriceToPips(const string symbol, const double priceDelta)
{
   if(StringFind(symbol,"XAUUSD")>=0) return priceDelta/0.10;
   if(StringFind(symbol,"JPY")>=0)    return priceDelta/0.01;
   return priceDelta/0.0001;
}

double PointsPerPip()
{ return (_Digits==3||_Digits==5)?10.0:1.0; }

double PriceToPipsTF(const string sym, double priceDelta)
{
   double point=SymbolInfoDouble(sym,SYMBOL_POINT);
   return priceDelta/(point*PointsPerPip());
}

int CountBotPositions()
{
   int c=0;
   for(int i=0;i<PositionsTotal();i++){
      ulong ticket=PositionGetTicket(i);
      if(PositionSelectByTicket(ticket))
         if(PositionGetInteger(POSITION_MAGIC)==MagicNumber&&
            PositionGetString(POSITION_SYMBOL)==_Symbol) c++;
   }
   return c;
}

//========================== ATR HELPERS ==============================

double GetATR_TF(const string sym,ENUM_TIMEFRAMES tf,int period)
{
   int handle=iATR(sym,tf,period);
   if(handle==INVALID_HANDLE) return 0.0;
   double buf[];
   ArraySetAsSeries(buf,true);
   int copied=CopyBuffer(handle,0,0,1,buf);
   IndicatorRelease(handle);
   return(copied==1)?buf[0]:0.0;
}

double GetATR_H1_Pips()
{
   if(hATR_H1==INVALID_HANDLE) return 0.0;
   double buf[1];
   if(CopyBuffer(hATR_H1,0,0,1,buf)<=0) return 0.0;
   return PriceToPips(_Symbol,buf[0]);
}

double GetATRMean_H1(int bars=100)
{
   if(hATR_H1==INVALID_HANDLE) return 0.0;
   double atrBuf[];
   ArraySetAsSeries(atrBuf,true);
   if(CopyBuffer(hATR_H1,0,0,bars,atrBuf)<bars) return 0.0;
   double sum=0.0;
   for(int i=0;i<bars;i++) sum+=atrBuf[i];
   return sum/bars;
}

double GetATRPercentile_H1()
{
   if(hATR_H1==INVALID_HANDLE) return 1.0;
   double atrBuf[1];
   if(CopyBuffer(hATR_H1,0,0,1,atrBuf)!=1) return 1.0;
   double atrMean=GetATRMean_H1(100);
   if(atrMean<=0.0) return 1.0;
   return atrBuf[0]/atrMean;
}

double GetATR()
{
   if(handleATR==INVALID_HANDLE) return 0.0;
   if(CopyBuffer(handleATR,0,0,1,atrBuffer)<=0) return 0.0;
   return atrBuffer[0];
}

double GetATRinPips(){return PriceToPips(_Symbol,GetATR());}

//========================== ADX HELPERS ==============================

double GetADX_H1_Value()
{
   if(hADX_H1==INVALID_HANDLE) return 0.0;
   double buf[];
   ArraySetAsSeries(buf,true);
   if(CopyBuffer(hADX_H1,0,0,1,buf)>0) return buf[0];
   return 0.0;
}

double GetADX_H1_Main(){return GetADX_H1_Value();}

double GetADX_H1_PlusDI()
{
   if(hADX_H1==INVALID_HANDLE) return 0.0;
   double buf[1];
   if(CopyBuffer(hADX_H1,1,0,1,buf)!=1) return 0.0;
   return buf[0];
}

double GetADX_H1_MinusDI()
{
   if(hADX_H1==INVALID_HANDLE) return 0.0;
   double buf[1];
   if(CopyBuffer(hADX_H1,2,0,1,buf)!=1) return 0.0;
   return buf[0];
}

double GetADXSlope_H1()
{
   if(hADX_H1==INVALID_HANDLE) return 0.0;
   double adxBuf[2];
   if(CopyBuffer(hADX_H1,0,0,2,adxBuf)!=2) return 0.0;
   return adxBuf[0]-adxBuf[1];
}

double GetCachedADX()
{
   static double cachedADX=0.0;
   static datetime lastBar=0;
   datetime currentBar=iTime(_Symbol,PERIOD_H1,0);
   if(currentBar!=lastBar){cachedADX=GetADX_H1_Value();lastBar=currentBar;}
   return cachedADX;
}

//========================== MACD / STOCH ============================

bool GetMACDMomentum(bool isBuy)
{
   if(g_macdH1Handle==INVALID_HANDLE) return true;
   double macdMain[2],macdSignal[2];
   if(CopyBuffer(g_macdH1Handle,0,0,2,macdMain)<2)   return true;
   if(CopyBuffer(g_macdH1Handle,1,0,2,macdSignal)<2) return true;
   if(isBuy) return(macdMain[1]>macdSignal[1]);
   else      return(macdMain[1]<macdSignal[1]);
}

bool GetStochasticFilter(bool isBuy)
{
   if(g_stoH1Handle==INVALID_HANDLE) return true;
   double stoMain[2],stoSignal[2];
   if(CopyBuffer(g_stoH1Handle,0,0,2,stoMain)<2)   return true;
   if(CopyBuffer(g_stoH1Handle,1,0,2,stoSignal)<2) return true;
   if(isBuy) return(stoMain[1]<78.0);
   else      return(stoMain[1]>22.0);
}

//========================== SCORE MOMENTUM ===========================

int MomentumScore(bool isBuy,double rsiH1,double adxVal)
{
   int score=0;
   if(UseRSIFilter){
      double minRSI=isBuy?RsiBuyMin:RsiSellMin;
      double maxRSI=isBuy?RsiBuyMax:RsiSellMax;
      if(adxVal>25.0){minRSI-=5.0;maxRSI+=5.0;}
      if(rsiH1>=minRSI&&rsiH1<=maxRSI) score++;
   } else score++;
   if(GetMACDMomentum(isBuy)) score++;
   if(GetStochasticFilter(isBuy)) score++;
   return score;
}

//========================== FILTERS ==================================

bool IsSpreadAcceptable()
{
   long spreadPoints=SymbolInfoInteger(_Symbol,SYMBOL_SPREAD);
   if(spreadPoints>MaxSpreadPips){
      PrintFormat("Spread: %d pts > %d max",spreadPoints,MaxSpreadPips);
      return false;
   }
   return true;
}

bool PassesATRVolatilityFilter()
{
   if(!EnableATRVolFilter) return true;
   double atrPips=GetATR_H1_Pips();
   if(atrPips<=0.0) return true;
   if(atrPips<AtrMinPips){
      PrintFormat("ATR H1: %.0f < %.0f",atrPips,AtrMinPips);
      return false;
   }
   return true;
}

bool PassesADXFilter()
{
   if(!EnableADXFilter) return true;
   double adxVal=GetCachedADX();
   if(adxVal<ADXMinStrength){
      PrintFormat("ADX: %.1f < %.1f",adxVal,ADXMinStrength);
      return false;
   }
   return true;
}

bool IsNewsTime()
{
   if(!EnableNewsFilter) return false;
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(),dt);
   return((dt.min>=0&&dt.min<=3)||(dt.min>=57&&dt.min<=59));
}

bool IsSessionAllowed()
{
   if(!EnableSessionFilter) return true;
   MqlDateTime tm;
   TimeToStruct(TimeCurrent(),tm);
   int timeNow=tm.hour*60+tm.min;
   string sessions[];
   int nb=StringSplit(AllowedSessions,';',sessions);
   for(int i=0;i<nb;i++){
      string range[];
      if(StringSplit(sessions[i],'-',range)==2){
         int start=(int)StringToInteger(StringSubstr(range[0],0,2))*60+
                   (int)StringToInteger(StringSubstr(range[0],3,2));
         int end  =(int)StringToInteger(StringSubstr(range[1],0,2))*60+
                   (int)StringToInteger(StringSubstr(range[1],3,2));
         if(timeNow>=start&&timeNow<=end) return true;
      }
   }
   return false;
}

//========================== SMC — STOP HUNT SEUL (v4.3-C) ============
//
// Stop Hunt / Liquidity Sweep :
// Les institutions poussent le prix au-delà d'un niveau évident
// pour déclencher les SL des retail traders
// puis reprennent dans l'autre direction
//
// DetectBullishStopHunt() — retournement haussier après stop hunt :
//   1. Prix H1[1] perce sous le plus bas des N dernières bougies H1
//      (bougie perce le plus bas récent = chasse les SL BUY)
//   2. Bougie H1[1] FERME au-dessus de ce plus bas
//      (retournement = institutions ont fini de collecter)
//   3. Mèche basse >= SMC_SHWickRatio * range total
//      (mèche longue = trace visible du stop hunt)
//   4. Mèche basse >= SMC_SHMinPips
//      (évite les micro-stop hunts insignifiants)
//
// DetectBearishStopHunt() — retournement baissier :
//   Logique inverse : perce le plus haut récent puis retourne
//
// Paramètres :
//   SMC_SHLookback  = 20 bougies H1 (profondeur d'analyse)
//   SMC_SHWickRatio = 0.40 (mèche >= 40% du range total)
//   SMC_SHMinPips   = 8.0 (taille min mèche XAUUSD)
//=====================================================================

bool DetectBullishStopHunt()
{
   // Stop hunt baissier → retournement haussier
   // La bougie H1[1] a percé un plus bas récent et fermé au-dessus

   double low1   = iLow  (_Symbol, PERIOD_H1, 1);
   double high1  = iHigh (_Symbol, PERIOD_H1, 1);
   double close1 = iClose(_Symbol, PERIOD_H1, 1);
   double open1  = iOpen (_Symbol, PERIOD_H1, 1);
   double range1 = high1 - low1;

   if(range1 <= 0.0) return false;

   // Cherche le plus bas récent sur les N dernières bougies H1
   // (exclut la bougie [1] qu'on analyse)
   int lowestIdx = iLowest(_Symbol, PERIOD_H1, MODE_LOW, SMC_SHLookback, 2);
   double recentLow = iLow(_Symbol, PERIOD_H1, lowestIdx);

   // Condition 1 : la bougie a percé sous le plus bas récent
   bool piercedLow = (low1 < recentLow);
   if(!piercedLow) return false;

   // Condition 2 : la bougie FERME au-dessus du plus bas récent
   // = retournement confirmé = stop hunt réel
   bool closedAbove = (close1 > recentLow);
   if(!closedAbove) return false;

   // Condition 3 : mèche basse significative
   // mèche = distance entre la base du corps et le bas de la bougie
   double lowerWick  = MathMin(open1, close1) - low1;
   double wickRatio  = lowerWick / range1;
   bool   longWick   = (wickRatio >= SMC_SHWickRatio);
   if(!longWick) return false;

   // Condition 4 : taille minimum de la mèche en pips
   double wickPips = PriceToPips(_Symbol, lowerWick);
   bool   bigEnough = (wickPips >= SMC_SHMinPips);
   if(!bigEnough) return false;

   PrintFormat("STOP HUNT HAUSSIER | Low1=%.2f RecLow=%.2f Pierce=%.1f pips | Wick=%.1f pips (%.0f pct)",
               low1, recentLow,
               PriceToPips(_Symbol, recentLow - low1),
               wickPips, wickRatio * 100.0);
   return true;
}

bool DetectBearishStopHunt()
{
   // Stop hunt haussier → retournement baissier
   // La bougie H1[1] a percé un plus haut récent et fermé en-dessous

   double low1   = iLow  (_Symbol, PERIOD_H1, 1);
   double high1  = iHigh (_Symbol, PERIOD_H1, 1);
   double close1 = iClose(_Symbol, PERIOD_H1, 1);
   double open1  = iOpen (_Symbol, PERIOD_H1, 1);
   double range1 = high1 - low1;

   if(range1 <= 0.0) return false;

   // Cherche le plus haut récent sur les N dernières bougies H1
   int highestIdx = iHighest(_Symbol, PERIOD_H1, MODE_HIGH, SMC_SHLookback, 2);
   double recentHigh = iHigh(_Symbol, PERIOD_H1, highestIdx);

   // Condition 1 : bougie perce au-dessus du plus haut récent
   bool piercedHigh = (high1 > recentHigh);
   if(!piercedHigh) return false;

   // Condition 2 : bougie FERME en-dessous du plus haut récent
   bool closedBelow = (close1 < recentHigh);
   if(!closedBelow) return false;

   // Condition 3 : mèche haute significative
   double upperWick  = high1 - MathMax(open1, close1);
   double wickRatio  = upperWick / range1;
   bool   longWick   = (wickRatio >= SMC_SHWickRatio);
   if(!longWick) return false;

   // Condition 4 : taille minimum
   double wickPips  = PriceToPips(_Symbol, upperWick);
   bool   bigEnough = (wickPips >= SMC_SHMinPips);
   if(!bigEnough) return false;

   PrintFormat("STOP HUNT BAISSIER | High1=%.2f RecHigh=%.2f Pierce=%.1f pips | Wick=%.1f pips (%.0f pct)",
               high1, recentHigh,
               PriceToPips(_Symbol, high1 - recentHigh),
               wickPips, wickRatio * 100.0);
   return true;
}

//--------------------------------------------------------------------
//  GetBearishOB_SLPrice()
//  Retourne le prix du SL pour un SELL basé sur l'OB bearish
//  = corps haut de la bougie de stop hunt H1[1] + buffer ATR_M15
//--------------------------------------------------------------------
double GetBearishOB_SLPrice()
{
   double open1  = iOpen (_Symbol, PERIOD_H1, 1);
   double close1 = iClose(_Symbol, PERIOD_H1, 1);

   // Corps haut de la bougie H1[1]
   double obBodyHigh = MathMax(open1, close1);

   // Buffer = ATR M15 × 0.3 (absorbe mèches de confirmation)
   double atrM15Price = PipsToPrice(_Symbol, GetATRinPips() * 0.3);

   double slPrice = obBodyHigh + atrM15Price;

   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   return NormalizeDouble(slPrice, digits);
}

//--------------------------------------------------------------------
//  GetBullishOB_SLPrice()
//  Retourne le prix du SL pour un BUY basé sur l'OB bullish
//  = corps bas de la bougie de stop hunt H1[1] - buffer ATR_M15
//--------------------------------------------------------------------
double GetBullishOB_SLPrice()
{
   double open1  = iOpen (_Symbol, PERIOD_H1, 1);
   double close1 = iClose(_Symbol, PERIOD_H1, 1);

   // Corps bas de la bougie H1[1]
   double obBodyLow = MathMin(open1, close1);

   // Buffer = ATR M15 × 0.3
   double atrM15Price = PipsToPrice(_Symbol, GetATRinPips() * 0.3);

   double slPrice = obBodyLow - atrM15Price;

   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   return NormalizeDouble(slPrice, digits);
}

//====================================================================
//  ÉTAPE 3 — EvaluateSMC() modifiée
//  Remplace ton EvaluateSMC() actuel par celui-ci
//====================================================================

bool EvaluateSMC(bool isBuy, int &smcScore)
{
   smcScore       = 0;
   g_lastOB_SL_Price = 0.0;   // Reset à chaque évaluation

   if(SMC_Mode == 0) return true;

   if(SMC_Mode == 3)
   {
      bool sh = isBuy ? DetectBullishStopHunt() : DetectBearishStopHunt();
      smcScore = sh ? 2 : 0;

      // ── Calcul SL structurel OB si Stop Hunt détecté ─────────────
      if(sh)
      {
         double obSLPrice = isBuy
            ? GetBullishOB_SLPrice()
            : GetBearishOB_SLPrice();

         // Vérification de cohérence :
         // Le SL doit être dans le bon sens par rapport au prix actuel
         double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
         double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
         double px  = isBuy ? ask : bid;

         bool slCoherent = isBuy
            ? (obSLPrice < px)    // SL BUY doit être sous le prix actuel
            : (obSLPrice > px);   // SL SELL doit être au-dessus du prix actuel

         if(slCoherent)
         {
            g_lastOB_SL_Price = obSLPrice;

            double slPipsOB = isBuy
               ? PriceToPips(_Symbol, px - obSLPrice)
               : PriceToPips(_Symbol, obSLPrice - px);

            PrintFormat("OB_SL | %s | OB_Body=%s | Buffer=ATR_M15×0.3 | SL=%.2f (%.1fpips depuis prix)",
                        isBuy ? "BUY" : "SELL",
                        isBuy ? "Low" : "High",
                        obSLPrice, slPipsOB);
         }
         else
         {
            // SL incohérent → on laisse g_lastOB_SL_Price = 0 → fallback ATR dans OnTick
            PrintFormat("OB_SL INCOHÉRENT | %s | obSLPrice=%.2f px=%.2f → fallback ATR",
                        isBuy ? "BUY" : "SELL", obSLPrice, px);
         }
      }

      PrintFormat("SMC Mode=3 (StopHunt) | %s | SH=%s | Score=%d | OB_SL=%.2f",
                  isBuy ? "BUY" : "SELL",
                  sh    ? "OUI" : "non",
                  smcScore,
                  g_lastOB_SL_Price);

      g_lastSMCScore = smcScore;

      if(SMC_Blocking && smcScore == 0)
      {
         PrintFormat("SMC BLOQUE: pas de stop hunt detecte pour %s",
                     isBuy ? "BUY" : "SELL");
         return false;
      }
   }

   return true;
}

//========================== COWORK / NEWS ============================
// ExportSignalLog — INCHANGÉ (déjà correct)
// Il écrit bien "SMC_Score" en colonne + la vraie valeur
 
void ExportSignalLog(string direction, double adx, double rsi,
                     double atr, bool validated, int smcScore = -1)
{
   string filename = "XAUUSD_signals_" +
                     TimeToString(TimeCurrent(), TIME_DATE) + ".csv";
   int handle = FileOpen(filename,
                FILE_WRITE|FILE_READ|FILE_CSV|FILE_ANSI|FILE_SHARE_READ, ',');
   if(handle == INVALID_HANDLE) return;
   FileSeek(handle, 0, SEEK_END);
   if(FileTell(handle) == 0)
      FileWrite(handle,"DateTime","Direction","ADX","RSI","ATR_Pips",
                "Status","SMC_Score","SMC_Mode");
   FileWrite(handle,
             TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES),
             direction,
             DoubleToString(adx, 2),
             DoubleToString(rsi, 2),
             DoubleToString(atr, 2),
             validated ? "VALIDE" : "REJETE",
             smcScore >= 0 ? IntegerToString(smcScore) : "-",
             IntegerToString(SMC_Mode));
   FileClose(handle);
}


void RequestNewsCheck()
{
   static datetime lastRequest=0;
   if(TimeCurrent()-lastRequest<60) return;
   lastRequest=TimeCurrent();
   int handle=FileOpen("news_check_request.txt",FILE_WRITE|FILE_ANSI|FILE_SHARE_READ);
   if(handle!=INVALID_HANDLE){
      FileWrite(handle,TimeToString(TimeCurrent(),TIME_DATE|TIME_MINUTES));
      FileClose(handle);
   }
}
 
bool IsNewsClear()
{
   int handle=FileOpen("news_block.txt",FILE_READ|FILE_ANSI|FILE_SHARE_WRITE);
   if(handle==INVALID_HANDLE) return true;
   string status="";
   while(!FileIsEnding(handle)) status+=FileReadString(handle);
   FileClose(handle);
   if(StringFind(status,"BLOCK")>=0){PrintFormat("NEWS BLOCK: %s",status);return false;}
   return true;
}


//========================== TREND FILTERS ============================

double GetEMA_H4_Cached(int handleH4)
{
   if(handleH4==INVALID_HANDLE) return 0.0;
   double buf[1];
   if(CopyBuffer(handleH4,0,0,1,buf)<=0) return 0.0;
   return buf[0];
}

bool IsH4TrendStrong()
{
   double ema20=GetEMA_H4_Cached(hEMA20_H4);
   double ema50=GetEMA_H4_Cached(hEMA50_H4);
   if(ema20<=0.0||ema50<=0.0) return true;
   return(PriceToPips(_Symbol,MathAbs(ema20-ema50))>=70.0);
}

bool IsCandleBodySignificant()
{
   double body=MathAbs(iClose(_Symbol,PERIOD_M15,1)-iOpen(_Symbol,PERIOD_M15,1));
   double atrSum=0.0;
   for(int i=1;i<=14;i++)
      atrSum+=(iHigh(_Symbol,PERIOD_M15,i)-iLow(_Symbol,PERIOD_M15,i));
   double avgRange=atrSum/14.0;
   if(avgRange<=0.0) return true;
   return(body>=avgRange*0.30);
}

bool IsAwayFromKeyLevels()
{
   if(!UseKeyLevelsFilter) return true;
   double price=iClose(_Symbol,PERIOD_M15,1);
   double modulo=MathMod(price,50.0);
   double distPips=MathMin(modulo,50.0-modulo)/0.10;
   if(distPips<12.0){PrintFormat("Niveau cle: %.1f pips",distPips);return false;}
   return true;
}

bool GetXAUUSDTrend(bool isBuy)
{
   double ema20=GetEMA_H4_Cached(hEMA20_H4);
   double ema50=GetEMA_H4_Cached(hEMA50_H4);
   double ema200=GetEMA_H4_Cached(hEMA200_H4);
   if(ema20<=0.0||ema50<=0.0) return true;
   double emaDiff=PriceToPips(_Symbol,MathAbs(ema20-ema50));
   double bufferPrice=PipsToPrice(_Symbol,30.0);
   bool aboveEMA200=(ema200<=0.0)||((ema20>ema200-bufferPrice)&&(ema50>ema200-bufferPrice));
   bool belowEMA200=(ema200<=0.0)||((ema20<ema200+bufferPrice)&&(ema50<ema200+bufferPrice));
   if(isBuy) return((ema20>ema50&&aboveEMA200)||(ema20>ema50&&emaDiff>40.0));
   else      return((ema20<ema50&&belowEMA200)||(ema20<ema50&&emaDiff>40.0));
}

int GetHigherTFTrend()
{
   if(!UseHigherTimeframeTrend||handleEMAHigh==INVALID_HANDLE) return 0;
   if(CopyBuffer(handleEMAHigh,0,0,2,emaHighBuffer)<=0) return 0;
   if(emaHighBuffer[0]>emaHighBuffer[1]) return  1;
   if(emaHighBuffer[0]<emaHighBuffer[1]) return -1;
   return 0;
}

//========================== PATTERN M15 ==============================

bool XAUUSDPatternV2(bool isBuy)
{
   double close2=iClose(_Symbol,PERIOD_M15,2),open2=iOpen(_Symbol,PERIOD_M15,2);
   double high2=iHigh(_Symbol,PERIOD_M15,2),low2=iLow(_Symbol,PERIOD_M15,2);
   double close1=iClose(_Symbol,PERIOD_M15,1),open1=iOpen(_Symbol,PERIOD_M15,1);
   double high1=iHigh(_Symbol,PERIOD_M15,1),low1=iLow(_Symbol,PERIOD_M15,1);
   double body1=MathAbs(close1-open1);
   double range1=(high1-low1>0)?(high1-low1):_Point;
   double body2=MathAbs(close2-open2);
   if(body1<_Point*5) return false;
   if(!IsCandleBodySignificant()) return false;
   if(isBuy){
      bool engulfing=(close2<open2)&&(close1>open1)&&(close1>open2)&&(open1<close2);
      double lowerWick=MathMin(open1,close1)-low1;
      bool pinBar=(close1>open1)&&(lowerWick>range1*0.55);
      bool insideBreak=(high1>high2)&&(low1>low2)&&(body2>body1*0.80);
      bool momentumBar=(close1>open1)&&(body1>range1*0.60);
      if(!engulfing&&!pinBar&&!insideBreak&&!momentumBar) return false;
   } else {
      bool engulfing=(close2>open2)&&(close1<open1)&&(close1<open2)&&(open1>close2);
      double upperWick=high1-MathMax(open1,close1);
      bool pinBar=(close1<open1)&&(upperWick>range1*0.55);
      bool insideBreak=(low1<low2)&&(high1<high2)&&(body2>body1*0.80);
      bool momentumBar=(close1<open1)&&(body1>range1*0.60);
      if(!engulfing&&!pinBar&&!insideBreak&&!momentumBar) return false;
   }
   return true;
}

//========================== ENTRY SIGNALS ============================

bool BuySignal(double emaFastH1,double emaSlowH1,double rsiH1,double atrPips)
{
   if(!IsSpreadAcceptable())  return false;
   if(!IsNewsClear())         return false;
   if(!IsSessionAllowed())    return false;
   if(UseATRFilter&&atrPips<AtrMinPips) return false;
   double adxVal=GetCachedADX();
   if(EnableADXFilter){
      if(adxVal<ADXMinStrength) return false;
      if(adxVal>ADXMaxStrength) return false;
   }
   if(UseEMA_H4){
      if(!GetXAUUSDTrend(true)) return false;
      if(UseH4TrendStrength&&adxVal<25.0&&!IsH4TrendStrong()) return false;
   }
   if(UseEMA_H1&&emaFastH1<emaSlowH1) return false;
   if(!IsAwayFromKeyLevels()) return false;
   int mScore=MomentumScore(true,rsiH1,adxVal);
   if(mScore<2) return false;
   if(UseCandleFilter&&!XAUUSDPatternV2(true)) return false;

   // ✅ v4.3-C : Évaluation SMC Stop Hunt
   int smcScore=0;
   if(!EvaluateSMC(true,smcScore)){
      ExportSignalLog("BUY",adxVal,rsiH1,atrPips,false,smcScore);
      return false;
   }

   PrintFormat("BUY VALIDE ADX=%.1f RSI=%.1f ATR=%.1f | StopHunt=%d | Blocking=%s",
               adxVal,rsiH1,atrPips,smcScore,SMC_Blocking?"OUI":"non");
   return true;
}

bool SellSignal(double emaFastH1,double emaSlowH1,double rsiH1,double atrPips)
{
   if(!IsSpreadAcceptable())  return false;
   if(!IsNewsClear())         return false;
   if(!IsSessionAllowed())    return false;
   if(UseATRFilter&&atrPips<AtrMinPips) return false;
   double adxVal=GetCachedADX();
   if(EnableADXFilter){
      if(adxVal<ADXMinStrength) return false;
      if(adxVal>ADXMaxStrength) return false;
   }
   if(UseEMA_H4){
      if(!GetXAUUSDTrend(false)) return false;
      if(UseH4TrendStrength&&adxVal<25.0&&!IsH4TrendStrong()) return false;
   }
   if(UseEMA_H1&&emaFastH1>emaSlowH1) return false;
   if(!IsAwayFromKeyLevels()) return false;
   int mScore=MomentumScore(false,rsiH1,adxVal);
   if(mScore<2) return false;
   if(UseCandleFilter&&!XAUUSDPatternV2(false)) return false;

   // ✅ v4.3-C : Évaluation SMC Stop Hunt
   int smcScore=0;
   if(!EvaluateSMC(false,smcScore)){
      ExportSignalLog("SELL",adxVal,rsiH1,atrPips,false,smcScore);
      return false;
   }

   PrintFormat("SELL VALIDE ADX=%.1f RSI=%.1f ATR=%.1f | StopHunt=%d | Blocking=%s",
               adxVal,rsiH1,atrPips,smcScore,SMC_Blocking?"OUI":"non");
   return true;
}

//========================== TP DYNAMIQUE =============================

int AdjustTP2(ENUM_POSITION_TYPE type)
{
   if(!UseDynamicTP) return TakeProfitPips2;
 
   double adx      = GetADX_H1_Main();
   double adxSlope = GetADXSlope_H1();
   double atrPct   = GetATRPercentile_H1();
   double atrPips  = GetATR_H1_Pips();
 
   // ── Régime ADX ─────────────────────────────────────────────────
   // Calibré sur XAUUSD M15 — validé sur série de backtests
   double multRegime;
   if     (adx < 18.0) multRegime = 0.90;   // range → TP conservateur
   else if(adx < 25.0) multRegime = 1.05;   // tendance faible → neutre
   else if(adx < 35.0) multRegime = 1.25;   // tendance modérée → TP large
   else                multRegime = 1.45;   // tendance forte → TP max
 
   // ── Momentum ADX Slope ─────────────────────────────────────────
   // ADX qui monte = tendance s'accélère → TP plus large
   // ADX qui baisse = tendance s'essoufle → TP plus serré
   double multMomentum = 1.0;
   if     (adxSlope >  0.8) multMomentum += 0.10;
   else if(adxSlope < -0.5) multMomentum -= 0.10;
 
   // ── ATR Percentile ─────────────────────────────────────────────
   // ATR actuel vs moyenne 100 périodes
   // ATR élevé = sessions volatiles → TP plus large
   double multATR = 1.0;
   if     (atrPct > 1.40) multATR += 0.18;  // volatilité > normale
   else if(atrPct < 0.70) multATR -= 0.12;  // volatilité < normale
 
   // ── Direction SELL — CORRECTION v4.5 ───────────────────────────
   // v4.2 : flat 0.90 → trop pénalisant
   // v4.3 : 0.85 range → toujours trop pénalisant
   // v4.5 : minimum 0.92 en range, 1.00 en forte tendance
   //
   // Raison institutionnelle :
   // Sur XAUUSD, les mouvements baissiers institutionnels
   // (breakout de support, liquidation de positions longues)
   // sont aussi violents que les haussiers
   // En forte tendance baissière (ADX>35) : SELL = BUY ✅
   double multDir;
   if(type == POSITION_TYPE_BUY)
   {
      multDir = 1.0;  // BUY : pas de réduction
   }
   else
   {
      // SELL : réduction minimale — jamais < 0.92
      if     (adx < 25.0) multDir = 0.92;  // range → léger ajustement
      else if(adx < 35.0) multDir = 0.96;  // tendance modérée → quasi-égal
      else                multDir = 1.00;  // tendance forte → SELL = BUY
   }
 
   // ── Session horaire ────────────────────────────────────────────
   // Chaque session a un profil de momentum différent
   MqlDateTime tmNow;
   TimeToStruct(TimeCurrent(), tmNow);
   int heure = tmNow.hour;
   double multSession;
   if     (heure >= 7  && heure < 11) multSession = 1.10;  // London : tendances nettes
   else if(heure >= 13 && heure < 16) multSession = 1.05;  // Overlap : momentum fort
   else if(heure >= 16 && heure < 18) multSession = 0.90;  // NY fade : volatilité baisse
   else if(heure >= 18 && heure < 20) multSession = 0.80;  // Clôture : TP serré
   else                                multSession = 0.95;  // Autres : neutre
 
   // ── Multiplicateur final ────────────────────────────────────────
   double multFinal = multRegime * multMomentum * multATR * multDir * multSession;
 
   // ── Plage TP [2.0R → 3.5R] ─────────────────────────────────────
   // 2.0R = minimum absolu (sinon R:R négatif)
   // 3.5R = maximum réaliste sur M15 XAUUSD
   // Au-delà → le RUNNER capture sans TP fixe
   double R      = (double)StopLossPips;
   double tpMin  = 2.0 * R;
   double tpMax  = 3.5 * R;
 
   // Normalisation [0..1] puis interpolation
   double multNorm = MathMax(0.0, MathMin(1.0,
                     (multFinal - 0.70) / (1.90 - 0.70)));
   int tp = (int)MathRound(tpMin + multNorm * (tpMax - tpMin));
 
   // ── Plafond ATR absolu × 3.0 ────────────────────────────────────
   // CORRECTION v4.5 : était × 2.5 → trop restrictif
   // Sur les grands mouvements institutionnels XAUUSD
   // le prix peut faire 2.5-3× l'ATR H1 dans une session
   // Ex : ATR = 80 pips → TP max = 240 pips (3R sur SL=80)
   if(atrPips > 20.0)  // guard : ATR valide (> 20 = toujours vrai XAUUSD)
   {
      int tpAtCap = (int)MathRound(atrPips * 3.0);
      if(tp > tpAtCap)
      {
         PrintFormat("TP_CAP ATR×3.0 : %d → %d (ATR=%.0f × 3.0)",
                     tp, tpAtCap, atrPips);
         tp = tpAtCap;
      }
   }
 
   // Sécurité : TP toujours >= 1.5R
   tp = MathMax(tp, (int)MathRound(1.5 * R));
 
   PrintFormat("TP_DYN v4.5 | %s | ADX=%.1f(slope%.2f) | ATR=%.0fpips(pct=%.2f) | "
               "%dh | M=%.2f | Dir=×%.2f | Sess=×%.2f | TP=%d(%.1fR)",
               (type == POSITION_TYPE_BUY ? "BUY" : "SELL"),
               adx, adxSlope, atrPips, atrPct, heure,
               multFinal, multDir, multSession,
               tp, tp / R);
   return tp;
}

//========================== LOT & SL/TP ==============================

double CalculateLotSize(int sl_pips)
{
   double volume_step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   double min_lot=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
   double max_lot=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
   if(FixedLot>0.0){
      double lot=MathMax(min_lot,MathMin(FixedLot,max_lot));
      double steps=MathFloor(lot/volume_step+1e-8);
      return NormalizeDouble(steps*volume_step,2);
   }
   double balance=AccountInfoDouble(ACCOUNT_BALANCE);
   double riskMoney=balance*RiskPercent/100.0;
   double tickValue=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_VALUE);
   double tickSize=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   if(tickValue<=0.0||tickSize<=0.0) return NormalizeDouble(min_lot,2);
   double lossPerLot=(sl_pips*SymbolInfoDouble(_Symbol,SYMBOL_POINT)*
                      PointsPerPip())*(tickValue/tickSize);
   if(lossPerLot<=0.0) return NormalizeDouble(min_lot,2);
   double rawLot=riskMoney/lossPerLot;
   double steps=MathFloor(rawLot/volume_step+1e-8);
   double lot=MathMax(min_lot,MathMin(steps*volume_step,max_lot));
   return NormalizeDouble(lot,2);
}

void BuildSLTPPrices(bool isBuy,double entryPrice,int sl_pips,int tp_pips,
                     double &slPrice,double &tpPrice)
{
   double slDelta=PipsToPrice(_Symbol,(double)sl_pips);
   double tpDelta=PipsToPrice(_Symbol,(double)tp_pips);
   int digits=(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
   if(isBuy){slPrice=NormalizeDouble(entryPrice-slDelta,digits);
              tpPrice=NormalizeDouble(entryPrice+tpDelta,digits);}
   else     {slPrice=NormalizeDouble(entryPrice+slDelta,digits);
              tpPrice=NormalizeDouble(entryPrice-tpDelta,digits);}
}

//====================================================================
 
string GetMarketRegimeLabel()
{
   double adx = GetCachedADX();
   if     (adx < 18.0) return "RANGE";
   else if(adx < 25.0) return "TENDANCE_FAIBLE";
   else if(adx < 35.0) return "TENDANCE_MODEREE";
   else                return "TENDANCE_FORTE";
}
 
string GetSessionLabel()
{
   MqlDateTime tm;
   TimeToStruct(TimeCurrent(), tm);
   int h = tm.hour;
   if(h >= 7  && h < 11) return "LONDON";
   if(h >= 11 && h < 13) return "LONDON_END";
   if(h >= 13 && h < 16) return "OVERLAP";
   if(h >= 16 && h < 18) return "NY_FADE";
   if(h >= 18 && h < 20) return "NY_CLOSE";
   return "ASIE";
}
 
string GetTrendBiasLabel(bool isBuy)
{
   // Retourne si le trade est aligné avec la tendance H4
   double ema20 = GetEMA_H4_Cached(hEMA20_H4);
   double ema50 = GetEMA_H4_Cached(hEMA50_H4);
   if(ema20 <= 0.0 || ema50 <= 0.0) return "TREND_INCONNU";
   bool h4Bullish = (ema20 > ema50);
   if(isBuy && h4Bullish)  return "ALIGNE_H4_HAUSSIER";
   if(!isBuy && !h4Bullish) return "ALIGNE_H4_BAISSIER";
   if(isBuy && !h4Bullish) return "CONTRE_TREND_H4";
   return "CONTRE_TREND_H4";
}
 
string GetSMCLabel()
{
   if(g_lastSMCScore == 2) return "STOPHUNT_CONFIRME";
   if(g_lastSMCScore == 1) return "STOPHUNT_PARTIEL";
   return "PAS_STOPHUNT";
}
 
string BuildTradeComment(bool isBuy, int slPips, int tpPips)
{
   // Construit un commentaire riche pour le CSV et le Journal
   // Format compact (max 63 chars pour MT5) :
   // "B|TEND_FT|LONDON|SH2|ADX32|A75|10h"
   MqlDateTime tm;
   TimeToStruct(TimeCurrent(), tm);
   double adx    = GetCachedADX();
   double atrPip = GetATR_H1_Pips();
 
   return StringFormat("%s|%s|%s|SH%d|ADX%.0f|A%.0f|%02dh|SL%d|TP%d",
      isBuy ? "BUY" : "SELL",
      GetMarketRegimeLabel(),
      GetSessionLabel(),
      g_lastSMCScore,
      adx,
      atrPip,
      tm.hour,
      slPips,
      tpPips);
}

//========================== OPEN / CLOSE TRADES ENRICHIS ============
 
bool OpenBuy(double lot, double slPrice, double tpPrice)
{
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(Slippage);
 
   // Calcul du SL et TP en pips pour le commentaire
   double ask      = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   int    slPips   = (int)MathRound(PriceToPips(_Symbol, MathAbs(ask - slPrice)));
   int    tpPips   = (int)MathRound(PriceToPips(_Symbol, MathAbs(tpPrice - ask)));
   double adx      = GetCachedADX();
   double atrPip   = GetATR_H1_Pips();
   string regime   = GetMarketRegimeLabel();
   string session  = GetSessionLabel();
   string trend    = GetTrendBiasLabel(true);
   string smcLabel = GetSMCLabel();
   string comment  = BuildTradeComment(true, slPips, tpPips);
 
   bool ok = trade.Buy(lot, _Symbol, 0.0, slPrice, tpPrice, comment);
 
   if(ok)
   {
      // Log institutionnel complet — visible dans le Journal MT5
      PrintFormat("╔══ TRADE OUVERT — BUY ══════════════════════════════");
      PrintFormat("║ SIGNAL    : BUY XAUUSD M15 @ %.2f", ask);
      PrintFormat("║ CONTEXTE  : Régime=%s | Session=%s", regime, session);
      PrintFormat("║ TENDANCE  : %s | EMA9>EMA40 H1 ✅", trend);
      PrintFormat("║ SMC       : %s (Score=%d)", smcLabel, g_lastSMCScore);
      PrintFormat("║ FILTRES   : ADX=%.1f | ATR_H1=%.0fpips", adx, atrPip);
      PrintFormat("║ RISK      : Lot=%.2f | SL=%dpips (%.2f) | TP=%dpips (%.2f)",
                  lot, slPips, slPrice, tpPips, tpPrice);
      PrintFormat("║ R:R CIBLE : %.1fR attendu",
                  tpPips > 0 ? (double)tpPips / slPips : 0.0);
      PrintFormat("║ RAISON    : %s + %s + Pattern M15 confirmé",
                  smcLabel, trend);
      PrintFormat("╚═══════════════════════════════════════════════════");
   }
   else
   {
      PrintFormat("╔══ BUY ÉCHOUÉ ══════════════════════════════════════");
      PrintFormat("║ Erreur=%d | Prix=%.2f | SL=%.2f | TP=%.2f",
                  GetLastError(), ask, slPrice, tpPrice);
      PrintFormat("╚═══════════════════════════════════════════════════");
   }
 
   return ok;
}
 
bool OpenSell(double lot, double slPrice, double tpPrice)
{
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(Slippage);
 
   double bid      = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   int    slPips   = (int)MathRound(PriceToPips(_Symbol, MathAbs(slPrice - bid)));
   int    tpPips   = (int)MathRound(PriceToPips(_Symbol, MathAbs(bid - tpPrice)));
   double adx      = GetCachedADX();
   double atrPip   = GetATR_H1_Pips();
   string regime   = GetMarketRegimeLabel();
   string session  = GetSessionLabel();
   string trend    = GetTrendBiasLabel(false);
   string smcLabel = GetSMCLabel();
   string comment  = BuildTradeComment(false, slPips, tpPips);
 
   bool ok = trade.Sell(lot, _Symbol, 0.0, slPrice, tpPrice, comment);
 
   if(ok)
   {
      PrintFormat("╔══ TRADE OUVERT — SELL ═════════════════════════════");
      PrintFormat("║ SIGNAL    : SELL XAUUSD M15 @ %.2f", bid);
      PrintFormat("║ CONTEXTE  : Régime=%s | Session=%s", regime, session);
      PrintFormat("║ TENDANCE  : %s | EMA9<EMA40 H1 ✅", trend);
      PrintFormat("║ SMC       : %s (Score=%d)", smcLabel, g_lastSMCScore);
      PrintFormat("║ FILTRES   : ADX=%.1f | ATR_H1=%.0fpips", adx, atrPip);
      PrintFormat("║ RISK      : Lot=%.2f | SL=%dpips (%.2f) | TP=%dpips (%.2f)",
                  lot, slPips, slPrice, tpPips, tpPrice);
      PrintFormat("║ R:R CIBLE : %.1fR attendu",
                  tpPips > 0 ? (double)tpPips / slPips : 0.0);
      PrintFormat("║ RAISON    : %s + %s + Pattern M15 confirmé",
                  smcLabel, trend);
      PrintFormat("╚═══════════════════════════════════════════════════");
   }
   else
   {
      PrintFormat("╔══ SELL ÉCHOUÉ ═════════════════════════════════════");
      PrintFormat("║ Erreur=%d | Prix=%.2f | SL=%.2f | TP=%.2f",
                  GetLastError(), bid, slPrice, tpPrice);
      PrintFormat("╚═══════════════════════════════════════════════════");
   }
 
   return ok;
}
 
bool PartialCloseByTicket(ulong ticket, double volume)
{
   // Lire le contexte AVANT la fermeture partielle
   double profitPips = 0.0;
   double R          = (double)StopLossPips;
   if(PositionSelectByTicket(ticket))
   {
      ENUM_POSITION_TYPE pt = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double op  = PositionGetDouble(POSITION_PRICE_OPEN);
      double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double px  = (pt == POSITION_TYPE_BUY) ? bid : ask;
      profitPips = (pt == POSITION_TYPE_BUY)
         ? PriceToPips(_Symbol, px - op)
         : PriceToPips(_Symbol, op - px);
      double slD = PositionGetDouble(POSITION_SL);
      if(slD > 0)
         R = PriceToPips(_Symbol, MathAbs(op - slD));
   }
 
   bool ok = trade.PositionClosePartial(ticket, volume);
 
   if(ok)
   {
      PrintFormat("╔══ FERMETURE PARTIELLE (50%%) ═══════════════════════");
      PrintFormat("║ Ticket    : %I64u", ticket);
      PrintFormat("║ Volume    : %.2f lot fermé", volume);
      PrintFormat("║ RAISON    : Sécurisation 50%% à 1.5R");
      PrintFormat("║ Profit    : +%.1fpips = +%.2fR atteint", profitPips, profitPips/R);
      PrintFormat("║ STRATÉGIE : 50%% fermé ici → 50%% court jusqu'au TP");
      PrintFormat("║ ÉTAT      : Position restante = RUNNER actif");
      PrintFormat("╚═══════════════════════════════════════════════════");
   }
   else
   {
      PrintFormat("║ Partial FAILED ticket=%I64u err=%d", ticket, GetLastError());
   }
 
   return ok;
}
 
bool ModifySLTPWithRetry(ulong ticket, double newSL, double newTP, int retries)
{
   trade.SetAsyncMode(false);
 
   double curSL_before = 0.0, curTP_before = 0.0;
   double openPrice    = 0.0;
   bool   isBuy        = true;
 
   for(int k = 0; k < retries; ++k)
   {
      if(!PositionSelectByTicket(ticket)) return false;
 
      curSL_before = PositionGetDouble(POSITION_SL);
      curTP_before = PositionGetDouble(POSITION_TP);
      openPrice    = PositionGetDouble(POSITION_PRICE_OPEN);
      isBuy        = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
 
      bool slSame = (newSL <= 0.0) || (MathAbs(curSL_before - newSL) < _Point);
      bool tpSame = (newTP <= 0.0) || (MathAbs(curTP_before - newTP) < _Point);
      if(slSame && tpSame) return true;
 
      if(trade.PositionModify(ticket, newSL, newTP))
      {
         // Détecter ce qui a changé et expliquer institutionnellement
         bool slChanged = !slSame;
         bool tpChanged = !tpSame;
 
         // Calculer la distance SL depuis l'ouverture
         double distFromOpen = 0.0;
         double profitPips   = 0.0;
         double R            = (double)StopLossPips;
         if(newSL > 0.0)
         {
            distFromOpen = PriceToPips(_Symbol, MathAbs(newSL - openPrice));
            double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
            double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
            double px  = isBuy ? bid : ask;
            profitPips = isBuy
               ? PriceToPips(_Symbol, px - openPrice)
               : PriceToPips(_Symbol, openPrice - px);
         }
         double profitR = (R > 0) ? profitPips / R : 0.0;
 
         // Détecter le type de modification pour expliquer la raison
         string raison = "PROTECTION";
         if(newSL > 0.0 && MathAbs(newSL - openPrice) < PipsToPrice(_Symbol, 5.0))
            raison = "BREAKEVEN";
         else if(newSL > 0.0 && newSL > (isBuy ? curSL_before : 0) &&
                 newSL > (isBuy ? openPrice : newSL))
            raison = "TRAILING_STOP";
         else if(newSL > 0.0 && MathAbs(newSL - openPrice) > PipsToPrice(_Symbol, 50.0))
            raison = "LOCK_PROFIT";
 
         if(slChanged)
         {
            double slMovePips = PriceToPips(_Symbol, MathAbs(newSL - curSL_before));
            PrintFormat("╔══ SL MODIFIÉ — %s ════════════════════════",
                        raison);
            PrintFormat("║ Ticket    : %I64u", ticket);
            PrintFormat("║ Direction : %s", isBuy ? "BUY" : "SELL");
            PrintFormat("║ Profit    : +%.1fpips = +%.2fR actuellement",
                        profitPips, profitR);
            PrintFormat("║ SL avant  : %.2f → SL après : %.2f",
                        curSL_before, newSL);
            PrintFormat("║ Déplacé   : %.1f pips dans le bon sens",
                        slMovePips);
 
            if(raison == "BREAKEVEN")
            {
               PrintFormat("║ LOGIQUE   : Capital protégé à l'entrée + 3 pips");
               PrintFormat("║            → Plus possible de perdre sur ce trade");
            }
            else if(raison == "TRAILING_STOP")
            {
               PrintFormat("║ LOGIQUE   : Trailing basé sur corps M15 (anti-mèche)");
               PrintFormat("║            ATR phase × distance = protection adaptative");
               PrintFormat("║            Profit lockés : %.1fpips (%.2fR)",
                           PriceToPips(_Symbol, MathAbs(newSL - openPrice)),
                           distFromOpen / R);
            }
            else if(raison == "LOCK_PROFIT")
            {
               PrintFormat("║ LOGIQUE   : Palier atteint → profit garanti");
               PrintFormat("║            %.2fR verrouillés définitivement",
                           distFromOpen / R);
            }
            else
            {
               PrintFormat("║ LOGIQUE   : SL déplacé → protection renforcée");
            }
            PrintFormat("╚═══════════════════════════════════════════════════");
         }
 
         if(tpChanged && newTP > 0.0)
         {
            PrintFormat("╔══ TP MODIFIÉ ══════════════════════════════════════");
            PrintFormat("║ Ticket    : %I64u", ticket);
            PrintFormat("║ TP avant  : %.2f → TP après : %.2f",
                        curTP_before, newTP);
            PrintFormat("║ LOGIQUE   : AdjustTP2 recalibré selon ADX/session/ATR");
            PrintFormat("╚═══════════════════════════════════════════════════");
         }
 
         return true;
      }
 
      PrintFormat("║ ModifySL Retry %d/%d ticket=%I64u ret=%u",
                  k+1, retries, ticket, trade.ResultRetcode());
   }
 
   PrintFormat("║ ModifySL ÉCHEC après %d tentatives ticket=%I64u",
               retries, ticket);
   return false;
}


//========================== PURGE TP1 TICKETS ========================

void PurgeClosedTickets()
{
   int n=ArraySize(g_tp1DoneTickets);
   if(n==0) return;
   ulong alive[];
   ArrayResize(alive,0);
   for(int i=0;i<n;i++)
      if(PositionSelectByTicket(g_tp1DoneTickets[i])){
         int sz=ArraySize(alive);
         ArrayResize(alive,sz+1);
         alive[sz]=g_tp1DoneTickets[i];
      }
   ArrayCopy(g_tp1DoneTickets,alive);
   ArrayResize(g_tp1DoneTickets,ArraySize(alive));
}

//========================== TRADE OUTCOME LOG ========================

void TriggerExcelReport()
{
   int handle=FileOpen("excel_refresh_trigger.txt",FILE_WRITE|FILE_ANSI|FILE_SHARE_READ);
   if(handle!=INVALID_HANDLE){
      FileWrite(handle,TimeToString(TimeCurrent(),TIME_DATE|TIME_MINUTES));
      FileClose(handle);
   }
}
 
void LogTradeOutcome(ulong ticket)
{
   if(!HistoryDealSelect(ticket)) return;
   double closePrice  =(double)HistoryDealGetDouble(ticket,DEAL_PRICE);
   double profit      =(double)HistoryDealGetDouble(ticket,DEAL_PROFIT);
   double volume      =(double)HistoryDealGetDouble(ticket,DEAL_VOLUME);
   double commission  =(double)HistoryDealGetDouble(ticket,DEAL_COMMISSION);
   double swap        =(double)HistoryDealGetDouble(ticket,DEAL_SWAP);
   datetime closeTime =(datetime)HistoryDealGetInteger(ticket,DEAL_TIME);
   long positionId    =(long)HistoryDealGetInteger(ticket,DEAL_POSITION_ID);
   double entryPrice  =closePrice;
   long openDealType  =DEAL_TYPE_BUY;
 
   if(HistorySelectByPosition(positionId)){
      int total=HistoryDealsTotal();
      for(int i=0;i<total;i++){
         ulong dTicket=HistoryDealGetTicket(i);
         if(HistoryDealGetInteger(dTicket,DEAL_ENTRY)==DEAL_ENTRY_IN&&
            HistoryDealGetInteger(dTicket,DEAL_POSITION_ID)==positionId){
            entryPrice   =(double)HistoryDealGetDouble(dTicket,DEAL_PRICE);
            openDealType =(long)HistoryDealGetInteger(dTicket,DEAL_TYPE);
            break;
         }
      }
   }
 
   double rawDelta   =(openDealType==DEAL_TYPE_BUY)?closePrice-entryPrice:entryPrice-closePrice;
   double profitPips =PriceToPips(_Symbol,rawDelta);
   double slDistance =(double)StopLossPips;
   double rr         =(slDistance>0.0)?profitPips/slDistance:0.0;
   double netUSD     =profit+commission+swap;
   string result     =(netUSD>=0.0)?"WIN":"LOSS";
   string typeStr    =(openDealType==DEAL_TYPE_BUY)?"BUY":"SELL";
 
   string filename="XAUUSD_trades_"+TimeToString(closeTime,TIME_DATE)+".csv";
   int handle=FileOpen(filename,FILE_WRITE|FILE_READ|FILE_CSV|FILE_ANSI|FILE_SHARE_READ,',');
   if(handle==INVALID_HANDLE) return;
 
   FileSeek(handle,0,SEEK_END);
   if(FileTell(handle)==0)
      // ✅ CORRIGÉ : "SMC_Score" au lieu de "SMC_Mode"
      FileWrite(handle,
         "CloseTime","Type","Volume","EntryPrice","ClosePrice",
         "SL_Pips","Profit_Pips","RR","Profit_USD","Commission","Swap",
         "Net_USD","Result","Comment","SMC_Score");
 
   FileWrite(handle,
      TimeToString(closeTime,TIME_DATE|TIME_MINUTES),
      typeStr,
      DoubleToString(volume,2),
      DoubleToString(entryPrice,2),
      DoubleToString(closePrice,2),
      IntegerToString((int)slDistance),
      DoubleToString(profitPips,1),
      DoubleToString(rr,2),
      DoubleToString(profit,2),
      DoubleToString(commission,2),
      DoubleToString(swap,2),
      DoubleToString(netUSD,2),
      result,
      HistoryDealGetString(ticket,DEAL_COMMENT),
      // ✅ CORRIGÉ : g_lastSMCScore au lieu de SMC_Mode
      // 0 = pas de stop hunt | 2 = stop hunt confirmé
      IntegerToString(g_lastSMCScore));
 
   FileClose(handle);
 
   PrintFormat("LOG %s | Entry=%.2f | Pips=%.1f | RR=%.2f | Net=%.2f | %s | SMC_Score=%d",
               typeStr, entryPrice, profitPips, rr, netUSD, result,
               g_lastSMCScore);
 
   TriggerExcelReport();
 
   if(result=="LOSS") consecutiveLosses++;
   else               consecutiveLosses=0;
}
 
void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
{
   if(trans.type!=TRADE_TRANSACTION_DEAL_ADD) return;
   if(HistoryDealSelect(trans.deal)){
      long entry=HistoryDealGetInteger(trans.deal,DEAL_ENTRY);
      if(entry==DEAL_ENTRY_OUT||entry==DEAL_ENTRY_INOUT)
         LogTradeOutcome(trans.deal);
   }
}

//--------------------------------------------------------------------
double GetCandleBodyRef(bool isBuy, int lookback = 5)
{
   double result = 0.0;
   if(isBuy)
   {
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
 
double GetRunnerTrailDist(double profR, double atrH1Pip, double R)
{
   double multATR;
   if     (profR < 3.0)  multATR = 1.4;
   else if(profR < 5.0)  multATR = 1.0;
   else if(profR < 7.0)  multATR = 0.7;
   else if(profR < 10.0) multATR = 0.5;
   else                  multATR = 0.35;
 
   double trailPips = atrH1Pip * multATR;
   trailPips = MathMax(15.0, MathMin(R * 2.0, trailPips));
   return PipsToPrice(_Symbol, trailPips);
}
 
//=====================================================================
 
double GetNormaleTrailDist(double profR, double atrH1Pip, double R)
{
   double multATR;
   if     (profR < 2.5) multATR = 1.1;
   else if(profR < 4.0) multATR = 0.9;
   else                 multATR = 0.7;
 
   double trailPips = atrH1Pip * multATR;
   trailPips = MathMax(20.0, MathMin(R * 2.5, trailPips));
   return PipsToPrice(_Symbol, trailPips);
}
 
//========================== MANAGE POSITIONS v2 =====================
 
void ManageOpenPositions()
{
   int total = PositionsTotal();
   if(total <= 0) return;
 
   // Purge des tickets fermés toutes les 5 minutes
   static datetime lastPurge = 0;
   if(TimeCurrent() - lastPurge >= 300)
   {
      PurgeClosedTickets();
      lastPurge = TimeCurrent();
   }
 
   double bid       = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask       = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double atrH1Pip  = GetATR_H1_Pips();   // ATR H1 → distance trailing
   double atrM15Pip = GetATRinPips();      // ATR M15 → TP Priority seuil
 
   double stopsLevel = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   double minSLDist  = stopsLevel * 1.5;
 
   // ── Identifier le RUNNER ───────────────────────────────────────
   // Runner = position la plus profitable en R parmi toutes les positions
   // La NORMALE = tous les autres tickets
   ulong  runnerTicket = 0;
   double bestRR       = -999.0;
 
   for(int i = 0; i < total; i++)
   {
      ulong t = PositionGetTicket(i);
      if(!PositionSelectByTicket(t)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC)  != MagicNumber) continue;
 
      ENUM_POSITION_TYPE tp = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double op  = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl  = PositionGetDouble(POSITION_SL);
      double px  = (tp == POSITION_TYPE_BUY) ? bid : ask;
      double pp  = (tp == POSITION_TYPE_BUY)
         ? PriceToPips(_Symbol, px - op)
         : PriceToPips(_Symbol, op - px);
      double slD = (sl != 0.0)
         ? PriceToPips(_Symbol, MathAbs(op - sl))
         : (double)StopLossPips;
      double R   = MathMax(slD, (double)StopLossPips);
      double rr  = (R > 0) ? pp / R : 0;
      if(rr > bestRR) { bestRR = rr; runnerTicket = t; }
   }
 
   // ── Boucle sur toutes les positions ───────────────────────────
   for(int i = total - 1; i >= 0; --i)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC)  != MagicNumber) continue;
 
      ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      bool isBuy    = (type == POSITION_TYPE_BUY);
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
         ? PriceToPips(_Symbol, MathAbs(openPrice - curSL))
         : 0.0;
      double R = MathMax(slDist, (double)StopLossPips);
      if(R <= 0.0) continue;
 
      // ── Heure courante ─────────────────────────────────────────
      MqlDateTime tmNow;
      TimeToStruct(TimeCurrent(), tmNow);
      bool isNYClose = (tmNow.hour * 60 + tmNow.min >= 20 * 60 + 10);
 
      // ── Sortie NY 20h10 — RUNNER seulement ─────────────────────
      // La NORMALE sort sur son TP → pas de sortie forcée
      if(isRunner && isNYClose)
      {
         PrintFormat("SORTIE NY RUNNER | ticket=%I64u | profit=%.1fR",
                     ticket, profitPips / R);
         trade.PositionClose(ticket);
         continue;
      }
 
      if(profitPips <= 0.0) continue;
 
      // ── Référence corps M15 anti-mèche ─────────────────────────
      double bodyRef = GetCandleBodyRef(isBuy, 5);
 
      // ── TP PRIORITY MODE ────────────────────────────────────────
      // LOGIQUE : ATR M15 = bruit naturel d'une bougie
      // Si prix est à moins de ATR_M15 × 1.2 du TP :
      //   → une mèche normale peut toucher le TP seule
      //   → suspendre le trailing → laisser le TP se toucher
      // Adaptatif : session calme (8 pips) → suspend à 9.6 pips
      //             session active (20 pips) → suspend à 24 pips
      bool   tpCloseEnough = false;
      double distToTP      = 0.0;
      if(curTP > 0.0 && !isRunner)
      {
         distToTP = isBuy
            ? PriceToPips(_Symbol, curTP - px)
            : PriceToPips(_Symbol, px - curTP);
 
         if(distToTP > 0.0 && distToTP < atrM15Pip * 1.2)
         {
            tpCloseEnough = true;
            PrintFormat("TP PRIORITY | dist=%.1fpips < ATR_M15×1.2=%.1fpips → suspendu",
                        distToTP, atrM15Pip * 1.2);
         }
      }
 
      double profitR = profitPips / R;
 
      //================================================================
      //   TRACK A — NORMALE
      //   Cible unique : toucher le TP fixé par AdjustTP2
      //================================================================
      if(!isRunner)
      {
         // 1. Breakeven à 1.0R ─────────────────────────────────────
         if(profitPips >= 1.0 * R)
         {
            double beDist = MathMax(PipsToPrice(_Symbol, 3.0), minSLDist);
            double newSL  = isBuy
               ? openPrice + beDist
               : openPrice - beDist;
            bool improve  = isBuy ? newSL > curSL : newSL < curSL;
            if(improve)
            {
               ModifySLTPWithRetry(ticket, newSL, curTP, MaxModifyRetries);
               PrintFormat("BE NORMALE | %.1fR → SL=%.2f", profitR, newSL);
            }
         }
 
         // 2. Partial close 50% à 1.5R ─────────────────────────────
         bool tp1Done = false;
         for(int k = 0; k < ArraySize(g_tp1DoneTickets); k++)
            if(g_tp1DoneTickets[k] == ticket) { tp1Done = true; break; }
 
         if(!tp1Done && profitPips >= 1.5 * R)
         {
            double vs = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
            int    ld = (vs < 0.1) ? 3 : (vs < 1.0) ? 2 : 0;
            double pv = NormalizeDouble(volume * 0.5, ld);
            double mv = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
            if(pv >= mv && PartialCloseByTicket(ticket, pv))
            {
               int sz = ArraySize(g_tp1DoneTickets);
               ArrayResize(g_tp1DoneTickets, sz + 1);
               g_tp1DoneTickets[sz] = ticket;
               PrintFormat("PARTIAL 50pct NORMALE | %.1fR | vol=%.2f", profitR, pv);
               continue;
            }
         }
 
         // 3. Trailing à 2.2R ──────────────────────────────────────
         // Démarre APRÈS le TP minimum (2.0R)
         // SUSPENDU si TP Priority actif
         if(profitPips >= 2.2 * R && EnableProfitRun)
         {
            if(tpCloseEnough)
            {
               // TP tout proche → on laisse le TP faire son travail
               PrintFormat("TP PRIORITY | %.1fpips → TP | trailing OFF", distToTP);
            }
            else
            {
               // TP encore loin → trailing actif pour protéger
               double trailDist = GetNormaleTrailDist(profitR, atrH1Pip, R);
               trailDist = MathMax(trailDist, minSLDist);
 
               double newSL = isBuy
                  ? bodyRef - trailDist
                  : bodyRef + trailDist;
 
               // Minimum : BE + 5 pips
               double minSL = isBuy
                  ? openPrice + PipsToPrice(_Symbol, 5.0)
                  : openPrice - PipsToPrice(_Symbol, 5.0);
               newSL = isBuy ? MathMax(newSL, minSL) : MathMin(newSL, minSL);
 
               // Filtre bruit : mouvement minimum 5 pips
               bool improve = isBuy
                  ? newSL > curSL + PipsToPrice(_Symbol, 5.0)
                  : newSL < curSL - PipsToPrice(_Symbol, 5.0);
 
               if(improve)
               {
                  ModifySLTPWithRetry(ticket, newSL, curTP, MaxModifyRetries);
                  PrintFormat("TRAIL NORMALE | %.1fR | SL→%.2f | dist=%.0fpips",
                     profitR, newSL, PriceToPips(_Symbol, trailDist));
               }
            }
         }
      }
 
      //================================================================
      //   TRACK B — RUNNER
      //   Capture les grands mouvements 3R → 10R+
      //   Trailing se resserre progressivement avec le profit
      //================================================================
      else
      {
         // 1. Breakeven doux à 1.5R ────────────────────────────────
         if(profitPips >= 1.5 * R)
         {
            double beDist = MathMax(PipsToPrice(_Symbol, 2.0), minSLDist);
            double newSL  = isBuy
               ? openPrice + beDist
               : openPrice - beDist;
            bool improve  = isBuy ? newSL > curSL : newSL < curSL;
            if(improve)
            {
               ModifySLTPWithRetry(ticket, newSL, 0, MaxModifyRetries);
               PrintFormat("BE RUNNER | %.1fR → SL=%.2f", profitR, newSL);
            }
         }
 
         // 2. Trailing progressif ──────────────────────────────────
         // Seuil de démarrage = TP calculé par AdjustTP2
         // COHÉRENCE : le runner démarre trailing là où la NORMALE toucherait son TP
         // → même "respiration" que la position normale
         int    tpDynPips   = AdjustTP2(type);
         double tpDynR      = (double)tpDynPips / R;
         double runnerStart = tpDynR * R;  // en pips de profit
 
         if(profitPips >= runnerStart && EnableProfitRun)
         {
            // Table progressive — se resserre avec le profit
            double trailDist = GetRunnerTrailDist(profitR, atrH1Pip, R);
            trailDist = MathMax(trailDist, minSLDist);
 
            double newSL = isBuy
               ? bodyRef - trailDist
               : bodyRef + trailDist;
 
            // Protection 30% : jamais rendre plus de 70% des gains
            double prot30       = profitPips * 0.30;
            double minProtectSL = isBuy
               ? openPrice + PipsToPrice(_Symbol, prot30)
               : openPrice - PipsToPrice(_Symbol, prot30);
            newSL = isBuy
               ? MathMax(newSL, minProtectSL)
               : MathMin(newSL, minProtectSL);
 
            // Anti-collé : SL pas trop près du prix actuel
            newSL = isBuy
               ? MathMax(newSL, px - trailDist)
               : MathMin(newSL, px + trailDist);
 
            // Filtre bruit adaptatif selon la phase
            // Plus on est loin dans le profit, moins on bouge le SL souvent
            double minMovePips = 8.0;
            if(profitR >= 7.0)       minMovePips = 3.0;
            else if(profitR >= 4.0)  minMovePips = 5.0;
 
            bool improve = isBuy
               ? newSL > curSL + PipsToPrice(_Symbol, minMovePips)
               : newSL < curSL - PipsToPrice(_Symbol, minMovePips);
 
            if(improve)
            {
               ModifySLTPWithRetry(ticket, newSL, 0, MaxModifyRetries);
 
               // Label de phase pour le Journal MT5
               string phase;
               if     (profitR >= 10.0) phase = ">10R(ATR×0.35)";
               else if(profitR >= 7.0)  phase = "7-10R(ATR×0.5)";
               else if(profitR >= 5.0)  phase = "5-7R(ATR×0.7)";
               else if(profitR >= 3.0)  phase = "3-5R(ATR×1.0)";
               else                     phase = "2-3R(ATR×1.4)";
 
               PrintFormat("TRAIL RUNNER | %.1fR | %s | SL→%.2f | "
                           "dist=%.0fpips | prot=%.0fpips",
                  profitR, phase, newSL,
                  PriceToPips(_Symbol, trailDist),
                  PriceToPips(_Symbol, MathAbs(newSL - openPrice)));
            }
         }
         else if(profitPips >= 1.5 * R && profitPips < runnerStart)
         {
            // En attente : entre BE et seuil TP → breakeven maintenu
            PrintFormat("RUNNER ATTENTE | %.1fR < %.1fR(seuil TP) | BE actif",
                        profitR, tpDynR);
         }
      }
   }
}

//========================== DEBUG ====================================

void DebugADX_RSIWindows(double rsiH1)
{
   double adx=GetADX_H1_Value();
   PrintFormat("ADX=%.1f RSI=%.1f BUY[%.1f..%.1f] SELL[%.1f..%.1f]%s",
      adx,rsiH1,
      RsiBuyMin+(adx>25.0?-5.0:0.0),RsiBuyMax+(adx>25.0?5.0:0.0),
      RsiSellMin+(adx>25.0?-5.0:0.0),RsiSellMax+(adx>25.0?5.0:0.0),
      adx>25.0?" (dyn)":"");
}

//========================== HISTORY UTILS ============================

void UpdateProfitHistory(double profit)
{
   profitHistory[profitIndex]=profit;
   profitIndex++;
   if(profitIndex>=ArraySize(profitHistory)){profitIndex=0;profitBufferFull=true;}
}

double GetAverageProfit()
{
   int count=profitBufferFull?ArraySize(profitHistory):profitIndex;
   if(count==0) return 0.0;
   double s=0.0;
   for(int i=0;i<count;i++) s+=profitHistory[i];
   return s/count;
}

//========================== OnInit ===================================

int OnInit()
{
   handleFastEMA=iMA(_Symbol,_Period,EmaFastPeriod,0,MODE_EMA,PRICE_CLOSE);
   handleSlowEMA=iMA(_Symbol,_Period,EmaSlowPeriod,0,MODE_EMA,PRICE_CLOSE);
   handleRSI=iRSI(_Symbol,_Period,RsiPeriod,PRICE_CLOSE);
   handleATR=iATR(_Symbol,_Period,14);
   handleEMAHigh=iMA(_Symbol,PERIOD_H4,EMAHigherPeriod,0,MODE_EMA,PRICE_CLOSE);
   handleADX=iADX(_Symbol,_Period,ADXPeriod);
   hADX_H1=iADX(_Symbol,PERIOD_H1,ADXPeriod);
   hATR_H1=iATR(_Symbol,PERIOD_H1,14);
   g_macdH1Handle=iMACD(_Symbol,PERIOD_H1,12,26,9,PRICE_CLOSE);
   g_stoH1Handle=iStochastic(_Symbol,PERIOD_H1,5,3,3,MODE_SMA,STO_LOWHIGH);
   hEMA20_H4=iMA(_Symbol,PERIOD_H4,20,0,MODE_EMA,PRICE_CLOSE);
   hEMA50_H4=iMA(_Symbol,PERIOD_H4,50,0,MODE_EMA,PRICE_CLOSE);
   hEMA200_H4=iMA(_Symbol,PERIOD_H4,200,0,MODE_EMA,PRICE_CLOSE);
   if(handleFastEMA==INVALID_HANDLE||handleSlowEMA==INVALID_HANDLE||
      handleRSI==INVALID_HANDLE||handleATR==INVALID_HANDLE||
      handleEMAHigh==INVALID_HANDLE||handleADX==INVALID_HANDLE||
      hADX_H1==INVALID_HANDLE||hATR_H1==INVALID_HANDLE||
      g_macdH1Handle==INVALID_HANDLE||g_stoH1Handle==INVALID_HANDLE||
      hEMA20_H4==INVALID_HANDLE||hEMA50_H4==INVALID_HANDLE||hEMA200_H4==INVALID_HANDLE){
      Print("CRITIQUE: handles invalides"); return INIT_FAILED;
   }
   ArraySetAsSeries(adxBuffer,true); ArraySetAsSeries(emaFastBuffer,true);
   ArraySetAsSeries(emaSlowBuffer,true); ArraySetAsSeries(rsiBuffer,true);
   ArraySetAsSeries(atrBuffer,true); ArraySetAsSeries(emaHighBuffer,true);
   ArrayResize(g_tp1DoneTickets,0);
   EventSetTimer(1);
   PrintFormat("RAY BOT v4.3-C XAUUSD M15 | SMC_Mode=%d (StopHunt) | Blocking=%s | Lookback=%d WickRatio=%.0f pct MinPips=%.0f",
               SMC_Mode, SMC_Blocking?"OUI":"non",
               SMC_SHLookback, SMC_SHWickRatio*100.0, SMC_SHMinPips);
   return INIT_SUCCEEDED;
}

//========================== OnDeinit =================================

void OnDeinit(const int reason)
{
   EventKillTimer();
   int handles[]={handleFastEMA,handleSlowEMA,handleRSI,handleATR,handleEMAHigh,handleADX,
                  hADX_H1,hATR_H1,g_macdH1Handle,g_stoH1Handle,hEMA20_H4,hEMA50_H4,hEMA200_H4};
   for(int i=0;i<ArraySize(handles);i++)
      if(handles[i]!=INVALID_HANDLE) IndicatorRelease(handles[i]);
   PrintFormat("OnDeinit: %d handles liberes",ArraySize(handles));
}

//========================== OnTimer ==================================

void OnTimer()
{
   static datetime lastLog=0;
   if(TimeCurrent()-lastLog>=10){
      PrintFormat("Heartbeat positions=%d trades/j=%d/%d",
                  CountBotPositions(),tradesToday,MaxDailyTrades);
      lastLog=TimeCurrent();
   }
   ManageOpenPositions();
}

//========================== OnTick ===================================

void OnTick()
{
   if(Bars(_Symbol,PERIOD_CURRENT)<100||Bars(_Symbol,PERIOD_H1)<100) return;
   if(handleFastEMA==INVALID_HANDLE||handleSlowEMA==INVALID_HANDLE||
      handleRSI==INVALID_HANDLE) return;
   if(CopyBuffer(handleFastEMA,0,0,3,emaFastBuffer)<0) return;
   if(CopyBuffer(handleSlowEMA,0,0,3,emaSlowBuffer)<0) return;
   if(CopyBuffer(handleRSI,0,0,2,rsiBuffer)<0) return;
   double emaFast=emaFastBuffer[1],emaSlow=emaSlowBuffer[1],rsiVal=rsiBuffer[1];
   static datetime lastDebug=0;
   if(TimeCurrent()-lastDebug>=30){DebugADX_RSIWindows(rsiVal);lastDebug=TimeCurrent();}
   MqlDateTime dtNow;
   TimeToStruct(TimeCurrent(),dtNow);
   if(dtNow.day!=lastDay){
      tradesToday=0;consecutiveLosses=0;lastDay=dtNow.day;
      PrintFormat("Reset journalier %02d/%02d/%04d",dtNow.day,dtNow.mon,dtNow.year);
   }
   if(IsNewsTime())                             return;
   RequestNewsCheck();
   if(!IsNewsClear())                           return;
   if(tradesToday>=MaxDailyTrades)              return;
   if(consecutiveLosses>=MaxConsecutiveLosses)  return;
   if(CountBotPositions()>=MaxOpenPositions)    return;
   if(!PassesATRVolatilityFilter())             return;
   if(!PassesADXFilter())                       return;
   double atrPips=GetATRinPips();
   bool buyOk=BuySignal(emaFast,emaSlow,rsiVal,atrPips);
   bool sellOk=SellSignal(emaFast,emaSlow,rsiVal,atrPips);
   int smcScoreBuy=0,smcScoreSell=0;
   if(buyOk){
      EvaluateSMC(true,smcScoreBuy);
      ExportSignalLog("BUY",GetCachedADX(),rsiVal,atrPips,true,smcScoreBuy);
   } else if(sellOk){
      EvaluateSMC(false,smcScoreSell);
      ExportSignalLog("SELL",GetCachedADX(),rsiVal,atrPips,true,smcScoreSell);
   } else {
      static datetime lastRejectLog=0;
      if(TimeCurrent()-lastRejectLog>=60){
         ExportSignalLog("--",GetCachedADX(),rsiVal,atrPips,false,0);
         lastRejectLog=TimeCurrent();
      }
   }
   int higherTrend=GetHigherTFTrend();
   if(UseHigherTimeframeTrend){
      if(higherTrend== 1) sellOk=false;
      if(higherTrend==-1) buyOk=false;
   }
   if(!buyOk&&!sellOk) return;
   static datetime lastTradeBar=0;
   datetime currentBar=iTime(_Symbol,PERIOD_M15,0);
   if(currentBar==lastTradeBar) return;
   int    slPips  = StopLossPips;   // Valeur de départ
   double slPrice = 0.0;            // Prix exact du SL (0 = calculé par BuildSLTPPrices)

   // ── Chemin 1 : SL Structurel OB (priorité maximale) ──────────────
   if(g_lastOB_SL_Price > 0.0)
   {
      double px = buyOk
         ? SymbolInfoDouble(_Symbol, SYMBOL_ASK)
         : SymbolInfoDouble(_Symbol, SYMBOL_BID);

      double slPipsOB = buyOk
         ? PriceToPips(_Symbol, px - g_lastOB_SL_Price)
         : PriceToPips(_Symbol, g_lastOB_SL_Price - px);

      // Validation : SL OB dans les limites acceptables
      if(slPipsOB >= (double)SL_FLOOR_PIPS && slPipsOB <= (double)OB_SL_MAX_PIPS)
      {
         slPrice = g_lastOB_SL_Price;   // Prix exact → passé directement à OpenBuy/OpenSell
         slPips  = (int)MathRound(slPipsOB);

         PrintFormat("SL_OB ✅ | Structurel | Price=%.2f | %.1fpips depuis entrée",
                     slPrice, slPipsOB);
      }
      else
      {
         // OB trop proche ou trop loin → fallback ATR
         PrintFormat("SL_OB hors limites (%.1fpips) → fallback ATR", slPipsOB);
         g_lastOB_SL_Price = 0.0;
      }
   }

   // ── Chemin 2 : SL ATR Dynamique (si OB non disponible) ───────────
   if(slPrice == 0.0)
   {
      if(UseATRStopLoss)
      {
         double atrH1Pips  = GetATR_H1_Pips();
         double atrM15Pips = GetATRinPips();

         if(atrH1Pips > 0.0 && atrM15Pips > 0.0)
         {
            double slFromH1  = atrH1Pips  * 0.75;
            double slFromM15 = atrM15Pips * 1.5;
            double rawSL     = MathMax(slFromH1, slFromM15);

            slPips = (int)MathRound(
               MathMax((double)SL_FLOOR_PIPS,
               MathMin((double)SL_CAP_PIPS, rawSL))
            );

            PrintFormat("SL_ATR | H1×0.75=%.0f | M15×1.5=%.0f | → slPips=%d",
                        slFromH1, slFromM15, slPips);
         }
         else
         {
            slPips = MathMax(StopLossPips, SL_FLOOR_PIPS);
            PrintFormat("SL_ATR | ATR indispo → fallback slPips=%d", slPips);
         }
      }
      else
      {
         // Floor de sécurité même si UseATRStopLoss=false
         slPips = MathMax(slPips, SL_FLOOR_PIPS);
      }
   }

   // ── Calcul lot basé sur slPips final ─────────────────────────────
   double lot = CalculateLotSize(slPips);
   if(lot < SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN)) return;

   // ── Entrée BUY ───────────────────────────────────────────────────
   if(buyOk)
   {
      int    tpPips = AdjustTP2(POSITION_TYPE_BUY);
      double slp, tpp;

      if(slPrice > 0.0)
      {
         // SL structurel OB : prix exact fourni → on calcule juste le TP
         double ask_p = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
         int    digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
         slp = slPrice;
         tpp = NormalizeDouble(ask_p + PipsToPrice(_Symbol, (double)tpPips), digits);
      }
      else
      {
         // SL ATR : utilise BuildSLTPPrices comme avant
         double ask_p = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
         BuildSLTPPrices(true, ask_p, slPips, tpPips, slp, tpp);
      }

      if(OpenBuy(lot, slp, tpp))
      {
         tradesToday++;
         lastTradeBar = currentBar;
         PrintFormat("TRADE BUY | Lot=%.2f | SL=%d (%.2f) | TP=%d | OB_struct=%s",
                     lot, slPips, slp, tpPips,
                     slPrice > 0.0 ? "OUI ✅" : "non (ATR)");
      }
   }

   // ── Entrée SELL ──────────────────────────────────────────────────
   else if(sellOk)
   {
      int    tpPips = AdjustTP2(POSITION_TYPE_SELL);
      double slp, tpp;

      if(slPrice > 0.0)
      {
         double bid_p = SymbolInfoDouble(_Symbol, SYMBOL_BID);
         int    digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
         slp = slPrice;
         tpp = NormalizeDouble(bid_p - PipsToPrice(_Symbol, (double)tpPips), digits);
      }
      else
      {
         double bid_p = SymbolInfoDouble(_Symbol, SYMBOL_BID);
         BuildSLTPPrices(false, bid_p, slPips, tpPips, slp, tpp);
      }

      if(OpenSell(lot, slp, tpp))
      {
         tradesToday++;
         lastTradeBar = currentBar;
         PrintFormat("TRADE SELL | Lot=%.2f | SL=%d (%.2f) | TP=%d | OB_struct=%s",
                     lot, slPips, slp, tpPips,
                     slPrice > 0.0 ? "OUI ✅" : "non (ATR)");
      }
   }
   
   double ask_p=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   double bid_p=SymbolInfoDouble(_Symbol,SYMBOL_BID);
   if(buyOk){
      int tpPips=AdjustTP2(POSITION_TYPE_BUY);
      double slp,tpp;
      BuildSLTPPrices(true,ask_p,slPips,tpPips,slp,tpp);
      if(OpenBuy(lot,slp,tpp)){
         tradesToday++;lastTradeBar=currentBar;
         PrintFormat("TRADE BUY Lot=%.2f SL=%d TP=%d SMC_SH=%d",
                     lot,slPips,tpPips,smcScoreBuy);
      }
   } else if(sellOk){
      int tpPips=AdjustTP2(POSITION_TYPE_SELL);
      double slp,tpp;
      BuildSLTPPrices(false,bid_p,slPips,tpPips,slp,tpp);
      if(OpenSell(lot,slp,tpp)){
         tradesToday++;lastTradeBar=currentBar;
         PrintFormat("TRADE SELL Lot=%.2f SL=%d TP=%d SMC_SH=%d",
                     lot,slPips,tpPips,smcScoreSell);
      }
   }
}
