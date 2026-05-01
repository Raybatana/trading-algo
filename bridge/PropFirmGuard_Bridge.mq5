//+------------------------------------------------------------------+
//|  PropFirmGuard_Bridge.mq5                                        |
//|  EA passif — envoie snapshots au backend toutes les 30 secondes  |
//|  Ne prend aucune position — surveillance uniquement              |
//|  Version 1.1 — IP corrigée + UTC timestamp                      |
//+------------------------------------------------------------------+
#property copyright "RAY BOT Project — PropFirm Guard"
#property version   "1.01"
#property strict

//--- Paramètres configurables dans MT5
input string BackendURL  = "https://web-production-d9674.up.railway.app/api/update";
input string FirmName    = "FTMO";
input double AccountSize = 36975.96;  // ← Ta vraie balance demo Axi
input string UserID      = "ray_demo";
input int    PingEvery   = 30;        // Secondes entre chaque envoi

//+------------------------------------------------------------------+
int OnInit()
{
   EventSetTimer(PingEvery);

   Print("╔══════════════════════════════════════╗");
   Print("║   PropFirm Guard Bridge v1.1         ║");
   Print("╠══════════════════════════════════════╣");
   Print("║ Firm     : ", FirmName);
   Print("║ Account  : ", AccountSize);
   Print("║ Backend  : ", BackendURL);
   Print("║ Ping     : toutes les ", PingEvery, "s");
   Print("╚══════════════════════════════════════╝");

   // Envoi immédiat au démarrage
   SendSnapshot();
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   Comment("");
   Print("PropFirm Guard Bridge arrêté. Raison : ", reason);
}

//+------------------------------------------------------------------+
void OnTimer()
{
   SendSnapshot();
}

//+------------------------------------------------------------------+
void SendSnapshot()
{
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double equity  = AccountInfoDouble(ACCOUNT_EQUITY);

   //--- Construction JSON
   string payload = "{";
   payload += "\"balance\":"      + DoubleToString(balance, 2)    + ",";
   payload += "\"equity\":"       + DoubleToString(equity, 2)     + ",";
   payload += "\"firm\":\""       + FirmName                      + "\",";
   payload += "\"account_size\":" + DoubleToString(AccountSize, 2)+ ",";
   payload += "\"user_id\":\""    + UserID                        + "\"";
   payload += "}";

   //--- Envoi HTTP
   char   post[];
   char   result[];
   string responseHeaders;
   int    payloadLen = StringLen(payload);

   ArrayResize(post, payloadLen);
   StringToCharArray(payload, post, 0, payloadLen);

   int httpCode = WebRequest(
      "POST",
      BackendURL,
      "Content-Type: application/json\r\n",
      5000,
      post,
      result,
      responseHeaders
   );

   //--- Gestion des erreurs
   if(httpCode == -1)
   {
      int    err    = GetLastError();
      string errMsg = "";

      if(err == 4014)
         errMsg = "Ajoute l'URL dans MT5 : Outils > Options > EA > WebRequest";
      else if(err == 5203)
         errMsg = "Backend non joignable — verifie que FastAPI tourne";
      else
         errMsg = "Erreur WebRequest : " + IntegerToString(err);

      Print("PROPFIRMGUARD ERROR: ", errMsg);
      Comment("PROPFIRM GUARD - ERREUR CONNEXION\n", errMsg);
      return;
   }

   //--- Retry sur HTTP 1003 (bug Wine connu)
   if(httpCode == 1003 || httpCode == 1001)
   {
      Print("[PropFirmGuard] HTTP 1003 - ping ignore (bug Wine transitoire)");
      return;
   }

   //--- Traitement reponse 200
   if(httpCode == 200)
   {
      string response = CharArrayToString(result);
      string status   = ExtractJsonString(response, "status");
      string score    = ExtractJsonNumber(response, "danger_score");
      string dailyRem = ExtractJsonNumber(response, "daily_remaining_pct");
      string totalRem = ExtractJsonNumber(response, "total_remaining_pct");
      string timeNow  = TimeToString(TimeCurrent(), TIME_SECONDS);
      string commentTxt = "";

      if(status == "SAFE")
      {
         commentTxt = "PropFirm Guard - SAFE\n"
                    + "Score : " + score + "/100\n"
                    + "Journalier restant : " + dailyRem + "%\n"
                    + "Total restant      : " + totalRem + "%\n"
                    + "Dernier ping : " + timeNow;
      }
      else if(status == "CAUTION")
      {
         commentTxt = "PropFirm Guard - ATTENTION\n"
                    + "Score : " + score + "/100\n"
                    + "Journalier restant : " + dailyRem + "%\n"
                    + "Total restant      : " + totalRem + "%\n"
                    + "Surveille tes positions\n"
                    + "Dernier ping : " + timeNow;
      }
      else if(status == "DANGER")
      {
         commentTxt = "PropFirm Guard - DANGER\n"
                    + "Score : " + score + "/100\n"
                    + "Journalier restant : " + dailyRem + "%\n"
                    + "Total restant      : " + totalRem + "%\n"
                    + "REDUIS TES POSITIONS MAINTENANT\n"
                    + "Dernier ping : " + timeNow;
         Alert("PROPFIRM GUARD DANGER — Score ", score, "/100");
      }
      else if(status == "STOP")
      {
         commentTxt = "PropFirm Guard - STOP TRADING\n"
                    + "Score : " + score + "/100\n"
                    + "Journalier restant : " + dailyRem + "%\n"
                    + "Total restant      : " + totalRem + "%\n"
                    + "FERME TOUT MAINTENANT\n"
                    + "Dernier ping : " + timeNow;
         Alert("STOP TRADING IMMEDIAT — PropFirm Guard Score ", score, "/100");
      }

      Comment(commentTxt);
      Print("[PropFirmGuard] ", timeNow,
            " | Score: ",   score,   "/100",
            " | Status: ",  status,
            " | Balance: ", DoubleToString(balance, 2),
            " | Equity: ",  DoubleToString(equity, 2));
   }
   else
   {
      Print("[PropFirmGuard] HTTP inattendu : ", httpCode);
   }
}

//+------------------------------------------------------------------+
string ExtractJsonString(string json, string key)
{
   string search = "\"" + key + "\":\"";
   int start = StringFind(json, search);
   if(start == -1) return "N/A";
   start += StringLen(search);
   int end = StringFind(json, "\"", start);
   if(end == -1) return "N/A";
   return StringSubstr(json, start, end - start);
}

//+------------------------------------------------------------------+
string ExtractJsonNumber(string json, string key)
{
   string search = "\"" + key + "\":";
   int start = StringFind(json, search);
   if(start == -1) return "N/A";
   start += StringLen(search);
   int end = start;
   while(end < StringLen(json))
   {
      ushort c = StringGetCharacter(json, end);
      if(c == ',' || c == '}') break;
      end++;
   }
   return StringSubstr(json, start, end - start);
}