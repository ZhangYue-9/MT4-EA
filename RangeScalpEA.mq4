#property strict

input string TradeSymbolKeyword = "XAUUSD";
input bool EnforceSymbolCheck = true;
input ENUM_TIMEFRAMES SignalTimeframe = PERIOD_M1;
input int MagicNumber = 26031011;
input double RiskPercentPerOrder = 0.5;
input double MaxAccountLossPercent = 50.0;
input double MaxBasketRiskPercentPerSide = 0.0;
input int SlippagePoints = 50;

input int MaxSpreadPoints = 120;
input int MaxAdditionsPerSide = 15;
input int MaxTotalOpenOrders = 30;
input bool AllowReverse = false;




input bool UseDailyContextFilter = true;
input int ConsolidationDays = 3;
input int TrendLookbackDays = 4;
input int TrendDirectionMinBars = 3;
input double TrendMoveMinUsd = 25.0;
input double DailyBreakToleranceUsd = 2.0;

input int MoveLookbackBars = 240;
input double InitialMoveUsd = 15.0;
input double AddStepUsd = 2.0;
input double StopLossUsd = 10.0;
input double TakeProfitUsd = 5.0;
input double BasketBreakEvenTriggerUsd = 1.0;
input double BasketProfitTargetMoney = 5.0;





double g_equityReference = 0.0;
bool g_tradingStopped = false;
string g_equityReferenceKey = "";
string g_buyAverageLineName = "RangeScalpEA_BuyAverageLine";
string g_buyTakeProfitLineName = "RangeScalpEA_BuyTakeProfitLine";
string g_buyStopLossLineName = "RangeScalpEA_BuyStopLossLine";
string g_sellAverageLineName = "RangeScalpEA_SellAverageLine";
string g_sellTakeProfitLineName = "RangeScalpEA_SellTakeProfitLine";
string g_sellStopLossLineName = "RangeScalpEA_SellStopLossLine";


int OnInit()

{
   g_equityReferenceKey = "RangeScalpEA_" + IntegerToString(AccountNumber()) + "_" + IntegerToString(MagicNumber) + "_" + Symbol();
   LoadEquityReference();
   UpdateChartPanel();
   Print("RangeScalpEA initialized for ", Symbol(), ".");
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason)
{
   Comment("");
   DeleteBasketLines();
}



void OnTick()
{
   RefreshRates();
   UpdateEquityReference();
   CheckEmergencyStop();

   if(g_tradingStopped)
   {
      if(CountOpenPositions() > 0)
         CloseAllPositions(-1);

      UpdateChartPanel();
      return;
   }

   ManageBasketLevels();
   UpdateChartPanel();

   if(!CanTradeNow())
      return;

   ProcessEntries();
   UpdateChartPanel();
}


void LoadEquityReference()
{

   if(GlobalVariableCheck(g_equityReferenceKey))
      g_equityReference = GlobalVariableGet(g_equityReferenceKey);

   if(g_equityReference <= 0.0)
      g_equityReference = AccountBalance();

   GlobalVariableSet(g_equityReferenceKey, g_equityReference);
}

void UpdateEquityReference()
{
   if(g_equityReference <= 0.0)
      LoadEquityReference();

   double currentBalance = AccountBalance();
   if(currentBalance > g_equityReference)
   {
      g_equityReference = currentBalance;
      GlobalVariableSet(g_equityReferenceKey, g_equityReference);
   }
}

void CheckEmergencyStop()
{
   if(g_tradingStopped || MaxAccountLossPercent <= 0.0)
      return;

   double combinedBasketProfit = GetCombinedBasketProfit();
   if(combinedBasketProfit >= 0.0)
      return;

   double maxAllowedLossMoney = AccountBalance() * MaxAccountLossPercent / 100.0;
   if((-combinedBasketProfit) < maxAllowedLossMoney)
      return;

   Print("Emergency stop triggered. Combined basket loss exceeded the allowed limit.");
   g_tradingStopped = true;
}



bool CanTradeNow()
{
   if(g_tradingStopped)
      return(false);

   if(EnforceSymbolCheck && StringFind(Symbol(), TradeSymbolKeyword, 0) < 0)
      return(false);

   if(!IsTradeAllowed())
      return(false);

   if(MarketInfo(Symbol(), MODE_SPREAD) > MaxSpreadPoints)
      return(false);

   if(iBars(Symbol(), SignalTimeframe) < MoveLookbackBars + 10)
      return(false);

   if(UseDailyContextFilter && iBars(Symbol(), PERIOD_D1) < ConsolidationDays + TrendLookbackDays + 5)
      return(false);

   if(UseDailyContextFilter && !IsDailyContextValid())
      return(false);

   return(true);
}

bool IsDailyContextValid()
{
   return(HasDirectionalDailyTrend() && HasContainedDailyRange());
}

bool HasDirectionalDailyTrend()
{
   int newestShift = ConsolidationDays + 1;
   int oldestShift = ConsolidationDays + TrendLookbackDays;
   double startClose = iClose(Symbol(), PERIOD_D1, oldestShift);
   double endClose = iClose(Symbol(), PERIOD_D1, newestShift);

   if(startClose == 0.0 || endClose == 0.0)
      return(false);

   int bullishCount = 0;
   int bearishCount = 0;

   for(int shift = newestShift; shift <= oldestShift; shift++)
   {
      double barOpen = iOpen(Symbol(), PERIOD_D1, shift);
      double barClose = iClose(Symbol(), PERIOD_D1, shift);

      if(barClose > barOpen)
         bullishCount++;
      else if(barClose < barOpen)
         bearishCount++;
   }

   double netMove = endClose - startClose;
   bool upTrend = (netMove >= TrendMoveMinUsd && bullishCount >= TrendDirectionMinBars);
   bool downTrend = (netMove <= -TrendMoveMinUsd && bearishCount >= TrendDirectionMinBars);

   return(upTrend || downTrend);
}

bool HasContainedDailyRange()
{
   for(int shift = 1; shift <= ConsolidationDays; shift++)
   {
      double currentHigh = iHigh(Symbol(), PERIOD_D1, shift);
      double currentLow = iLow(Symbol(), PERIOD_D1, shift);
      double previousHigh = iHigh(Symbol(), PERIOD_D1, shift + 1);
      double previousLow = iLow(Symbol(), PERIOD_D1, shift + 1);

      if(currentHigh > previousHigh + DailyBreakToleranceUsd)
         return(false);

      if(currentLow < previousLow - DailyBreakToleranceUsd)
         return(false);
   }

   return(true);
}

void ProcessEntries()
{
   double highestHigh = 0.0;
   double lowestLow = 0.0;
   int highestShift = -1;
   int lowestShift = -1;

   if(!GetImpulseData(highestHigh, lowestLow, highestShift, lowestShift))
      return;

   bool buySignal = IsBuySignal(highestHigh, highestShift, lowestShift);
   bool sellSignal = IsSellSignal(lowestLow, highestShift, lowestShift);

   if(buySignal && sellSignal)
   {
      double buyDistance = highestHigh - Ask;
      double sellDistance = Bid - lowestLow;

      if(buyDistance > sellDistance)
         sellSignal = false;
      else if(sellDistance > buyDistance)
         buySignal = false;
      else
         return;
   }

   if(AllowReverse)
   {
      if(buySignal && CountOpenPositionsByType(OP_SELL) > 0)
         CloseAllPositions(OP_SELL);

      if(sellSignal && CountOpenPositionsByType(OP_BUY) > 0)
         CloseAllPositions(OP_BUY);
   }

   int buyCount = CountOpenPositionsByType(OP_BUY);
   int sellCount = CountOpenPositionsByType(OP_SELL);
   int maxOrdersPerSide = MaxAdditionsPerSide + 1;

   if(buySignal)
   {
      if(buyCount == 0)
      {
         OpenTrade(OP_BUY);
         return;
      }

      if(buyCount > 0 && buyCount < maxOrdersPerSide && ShouldAddBuy())
      {
         OpenTrade(OP_BUY);
         return;
      }
   }

   if(sellSignal)
   {
      if(sellCount == 0)
      {
         OpenTrade(OP_SELL);
         return;
      }

      if(sellCount > 0 && sellCount < maxOrdersPerSide && ShouldAddSell())
      {
         OpenTrade(OP_SELL);
         return;
      }
   }


}

bool GetImpulseData(double &highestHigh, double &lowestLow, int &highestShift, int &lowestShift)
{
   highestShift = iHighest(Symbol(), SignalTimeframe, MODE_HIGH, MoveLookbackBars, 1);
   lowestShift = iLowest(Symbol(), SignalTimeframe, MODE_LOW, MoveLookbackBars, 1);

   if(highestShift < 0 || lowestShift < 0)
      return(false);

   highestHigh = iHigh(Symbol(), SignalTimeframe, highestShift);
   lowestLow = iLow(Symbol(), SignalTimeframe, lowestShift);

   if(highestHigh <= 0.0 || lowestLow <= 0.0 || highestHigh <= lowestLow)
      return(false);

   return(true);
}

bool IsBuySignal(double highestHigh, int highestShift, int lowestShift)
{
   if(highestShift <= lowestShift)
      return(false);

   return((highestHigh - Ask) >= InitialMoveUsd);
}

bool IsSellSignal(double lowestLow, int highestShift, int lowestShift)
{
   if(lowestShift <= highestShift)
      return(false);

   return((Bid - lowestLow) >= InitialMoveUsd);
}

bool ShouldAddBuy()
{
   double lowestBuyPrice = GetExtremeOpenPrice(OP_BUY, true);
   if(lowestBuyPrice <= 0.0)
      return(false);

   return(Ask <= lowestBuyPrice - AddStepUsd - (Point * 2));
}

bool ShouldAddSell()
{
   double highestSellPrice = GetExtremeOpenPrice(OP_SELL, false);
   if(highestSellPrice <= 0.0)
      return(false);

   return(Bid >= highestSellPrice + AddStepUsd + (Point * 2));
}

bool OpenTrade(int orderType)
{
   RefreshRates();

   if(CountOpenPositions() >= MaxTotalOpenOrders)
   {
      Print("Max total open orders reached. Trade skipped.");
      return(false);
   }

   double stopDistance = StopLossUsd;

   double takeDistance = TakeProfitUsd;
   double minStopDistance = GetMinStopDistance();

   if(stopDistance < minStopDistance)
      stopDistance = minStopDistance;

   if(takeDistance < minStopDistance)
      takeDistance = minStopDistance;

   double lots = CalculateLots(stopDistance);
   if(lots <= 0.0)
   {
      Print("Lot size <= 0. Trade skipped.");
      return(false);
   }

   double entryPrice = (orderType == OP_BUY) ? Ask : Bid;
   if(!IsBasketRiskWithinLimit(orderType, lots, entryPrice))
      return(false);

   if(AccountFreeMarginCheck(Symbol(), orderType, lots) <= 0)
   {
      Print("Not enough free margin. Trade skipped.");
      return(false);
   }

   double stopLoss = 0.0;
   double takeProfit = 0.0;


   if(orderType == OP_BUY)
   {
      stopLoss = NormalizeDouble(entryPrice - stopDistance, Digits);
      takeProfit = NormalizeDouble(entryPrice + takeDistance, Digits);
   }
   else
   {
      stopLoss = NormalizeDouble(entryPrice + stopDistance, Digits);
      takeProfit = NormalizeDouble(entryPrice - takeDistance, Digits);
   }

   string comment = (orderType == OP_BUY) ? "RangeScalpEA Buy" : "RangeScalpEA Sell";
   color arrowColor = (orderType == OP_BUY) ? clrDodgerBlue : clrTomato;

   int ticket = OrderSend(Symbol(), orderType, lots, entryPrice, SlippagePoints, stopLoss, takeProfit, comment, MagicNumber, 0, arrowColor);
   if(ticket < 0)
   {
      int errorCode = GetLastError();
      Print("OrderSend failed. Error = ", errorCode);
      ResetLastError();
      return(false);
   }

   Print("Order opened. Ticket = ", ticket, ", Lots = ", DoubleToString(lots, GetLotDigits()));
   SyncBasketLevels(orderType);
   return(true);
}


void ManageBasketLevels()
{
   RefreshRates();
   SyncBasketLevels(OP_BUY);
   SyncBasketLevels(OP_SELL);
}

void SyncBasketLevels(int orderType)
{
   int orderCount = 0;
   double averageOpenPrice = 0.0;
   double basketTotalProfit = 0.0;
   double stopLossTarget = 0.0;
   double takeProfitTarget = 0.0;
   bool moveToBreakEven = false;

   GetBasketStats(orderType, orderCount, averageOpenPrice, basketTotalProfit);
   if(orderCount <= 0)
      return;

   if(BasketProfitTargetMoney > 0.0 && basketTotalProfit >= BasketProfitTargetMoney)
   {
      CloseAllPositions(orderType);
      return;
   }

   if(!GetBasketTargetPrices(orderType, orderCount, averageOpenPrice, stopLossTarget, takeProfitTarget, moveToBreakEven))
      return;

   if(IsBasketExitTriggered(orderType, stopLossTarget, takeProfitTarget))
   {
      CloseAllPositions(orderType);
      return;
   }

   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      if(!OrderSelect(i, SELECT_BY_POS, MODE_TRADES))
         continue;

      if(OrderSymbol() != Symbol())
         continue;

      if(OrderMagicNumber() != MagicNumber)
         continue;

      if(OrderType() != orderType)
         continue;

      bool stopChanged = MathAbs(OrderStopLoss() - stopLossTarget) > (Point * 0.5);
      bool takeChanged = MathAbs(OrderTakeProfit() - takeProfitTarget) > (Point * 0.5);
      if(!stopChanged && !takeChanged)
         continue;

      SafeOrderModify(OrderTicket(), OrderOpenPrice(), stopLossTarget, takeProfitTarget, moveToBreakEven ? clrGold : clrAqua);
   }
}




void CloseAllPositions(int orderType)
{
   RefreshRates();

   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      if(!OrderSelect(i, SELECT_BY_POS, MODE_TRADES))
         continue;

      if(OrderSymbol() != Symbol())
         continue;

      if(OrderMagicNumber() != MagicNumber)
         continue;

      int currentType = OrderType();
      if(currentType != OP_BUY && currentType != OP_SELL)
         continue;

      if(orderType != -1 && currentType != orderType)
         continue;

      SafeOrderClose(OrderTicket(), OrderLots(), currentType);
      RefreshRates();
   }
}

bool IsRetryableTradeError(int errorCode)
{
   return(errorCode == ERR_SERVER_BUSY ||
          errorCode == ERR_PRICE_CHANGED ||
          errorCode == ERR_BROKER_BUSY ||
          errorCode == ERR_OFF_QUOTES ||
          errorCode == ERR_REQUOTE ||
          errorCode == ERR_TRADE_CONTEXT_BUSY);
}

bool SafeOrderModify(int ticket, double openPrice, double stopLoss, double takeProfit, color arrowColor)
{
   for(int attempt = 1; attempt <= 3; attempt++)
   {
      RefreshRates();
      ResetLastError();
      if(OrderModify(ticket, openPrice, stopLoss, takeProfit, 0, arrowColor))
         return(true);

      int errorCode = GetLastError();
      Print("OrderModify failed. Ticket = ", ticket, " Attempt = ", attempt, " Error = ", errorCode);
      if(!IsRetryableTradeError(errorCode))
      {
         ResetLastError();
         return(false);
      }
   }

   ResetLastError();
   return(false);
}

bool SafeOrderClose(int ticket, double lots, int orderType)
{
   for(int attempt = 1; attempt <= 3; attempt++)
   {
      RefreshRates();
      double closePrice = (orderType == OP_BUY) ? Bid : Ask;
      ResetLastError();
      if(OrderClose(ticket, lots, closePrice, SlippagePoints, clrSilver))
         return(true);

      int errorCode = GetLastError();
      Print("OrderClose failed. Ticket = ", ticket, " Attempt = ", attempt, " Error = ", errorCode);
      if(!IsRetryableTradeError(errorCode))
      {
         ResetLastError();
         return(false);
      }
   }

   ResetLastError();
   return(false);
}

int CountOpenPositionsByType(int orderType)
{

   int count = 0;

   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      if(!OrderSelect(i, SELECT_BY_POS, MODE_TRADES))
         continue;

      if(OrderSymbol() != Symbol())
         continue;

      if(OrderMagicNumber() != MagicNumber)
         continue;

      if(OrderType() == orderType)
         count++;
   }

   return(count);
}

int CountOpenPositions()
{
   int count = 0;

   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      if(!OrderSelect(i, SELECT_BY_POS, MODE_TRADES))
         continue;

      if(OrderSymbol() != Symbol())
         continue;

      if(OrderMagicNumber() != MagicNumber)
         continue;

      int orderType = OrderType();
      if(orderType == OP_BUY || orderType == OP_SELL)
         count++;
   }

   return(count);
}

double GetCombinedBasketProfit()
{
   double totalProfit = 0.0;

   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      if(!OrderSelect(i, SELECT_BY_POS, MODE_TRADES))
         continue;

      if(OrderSymbol() != Symbol())
         continue;

      if(OrderMagicNumber() != MagicNumber)
         continue;

      int orderType = OrderType();
      if(orderType != OP_BUY && orderType != OP_SELL)
         continue;

      totalProfit += OrderProfit() + OrderSwap() + OrderCommission();
   }

   return(totalProfit);
}

void GetBasketStats(int orderType, int &orderCount, double &averageOpenPrice, double &totalProfit)
{
   orderCount = 0;
   averageOpenPrice = 0.0;
   totalProfit = 0.0;
   double totalLots = 0.0;
   double weightedOpenPrice = 0.0;

   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      if(!OrderSelect(i, SELECT_BY_POS, MODE_TRADES))
         continue;

      if(OrderSymbol() != Symbol())
         continue;

      if(OrderMagicNumber() != MagicNumber)
         continue;

      if(OrderType() != orderType)
         continue;

      orderCount++;
      totalLots += OrderLots();
      weightedOpenPrice += OrderOpenPrice() * OrderLots();
      totalProfit += OrderProfit() + OrderSwap() + OrderCommission();
   }

   if(totalLots > 0.0)
      averageOpenPrice = NormalizeDouble(weightedOpenPrice / totalLots, Digits);
}

bool GetBasketTargetPrices(int orderType, int orderCount, double averageOpenPrice, double &stopLossTarget, double &takeProfitTarget, bool &moveToBreakEven)
{
   stopLossTarget = 0.0;
   takeProfitTarget = 0.0;
   moveToBreakEven = false;

   if(orderCount <= 0 || averageOpenPrice <= 0.0)
      return(false);

   double minStopDistance = GetMinStopDistance();
   double requiredBreakEvenTrigger = MathMax(BasketBreakEvenTriggerUsd, minStopDistance);

   if(orderType == OP_BUY)
   {
      moveToBreakEven = (Bid - averageOpenPrice >= requiredBreakEvenTrigger);
      stopLossTarget = moveToBreakEven ? averageOpenPrice : averageOpenPrice - StopLossUsd;
      takeProfitTarget = averageOpenPrice + TakeProfitUsd;
   }
   else if(orderType == OP_SELL)
   {
      moveToBreakEven = (averageOpenPrice - Ask >= requiredBreakEvenTrigger);
      stopLossTarget = moveToBreakEven ? averageOpenPrice : averageOpenPrice + StopLossUsd;
      takeProfitTarget = averageOpenPrice - TakeProfitUsd;
   }
   else
   {
      return(false);
   }

   stopLossTarget = NormalizeDouble(stopLossTarget, Digits);
   takeProfitTarget = NormalizeDouble(takeProfitTarget, Digits);
   return(true);
}

bool IsBasketExitTriggered(int orderType, double stopLossTarget, double takeProfitTarget)
{
   if(orderType == OP_BUY)
      return(Bid <= stopLossTarget || Bid >= takeProfitTarget);

   if(orderType == OP_SELL)
      return(Ask >= stopLossTarget || Ask <= takeProfitTarget);

   return(false);
}

double CalculateProfitAtTargetPrice(int orderType, double openPrice, double targetPrice, double lots)
{
   double tickValue = MarketInfo(Symbol(), MODE_TICKVALUE);
   double tickSize = MarketInfo(Symbol(), MODE_TICKSIZE);

   if(lots <= 0.0 || tickValue <= 0.0 || tickSize <= 0.0)
      return(0.0);

   double priceMove = 0.0;
   if(orderType == OP_BUY)
      priceMove = targetPrice - openPrice;
   else if(orderType == OP_SELL)
      priceMove = openPrice - targetPrice;
   else
      return(0.0);

   return((priceMove / tickSize) * tickValue * lots);
}

bool GetProjectedBasketTargets(int orderType, double candidateLots, double candidateOpenPrice, int &projectedOrderCount, double &projectedAverageOpenPrice, double &stopLossTarget, double &takeProfitTarget, bool &moveToBreakEven)
{
   projectedOrderCount = 0;
   projectedAverageOpenPrice = 0.0;
   stopLossTarget = 0.0;
   takeProfitTarget = 0.0;
   moveToBreakEven = false;
   double totalLots = 0.0;
   double weightedOpenPrice = 0.0;

   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      if(!OrderSelect(i, SELECT_BY_POS, MODE_TRADES))
         continue;

      if(OrderSymbol() != Symbol())
         continue;

      if(OrderMagicNumber() != MagicNumber)
         continue;

      if(OrderType() != orderType)
         continue;

      projectedOrderCount++;
      totalLots += OrderLots();
      weightedOpenPrice += OrderOpenPrice() * OrderLots();
   }

   if(candidateLots > 0.0 && candidateOpenPrice > 0.0)
   {
      projectedOrderCount++;
      totalLots += candidateLots;
      weightedOpenPrice += candidateOpenPrice * candidateLots;
   }

   if(totalLots <= 0.0)
      return(false);

   projectedAverageOpenPrice = NormalizeDouble(weightedOpenPrice / totalLots, Digits);
   return(GetBasketTargetPrices(orderType, projectedOrderCount, projectedAverageOpenPrice, stopLossTarget, takeProfitTarget, moveToBreakEven));
}

double GetProjectedBasketRiskMoney(int orderType, double candidateLots, double candidateOpenPrice)
{
   int projectedOrderCount = 0;
   double projectedAverageOpenPrice = 0.0;
   double stopLossTarget = 0.0;
   double takeProfitTarget = 0.0;
   bool moveToBreakEven = false;

   if(!GetProjectedBasketTargets(orderType, candidateLots, candidateOpenPrice, projectedOrderCount, projectedAverageOpenPrice, stopLossTarget, takeProfitTarget, moveToBreakEven))
      return(0.0);

   double projectedProfitAtStop = 0.0;

   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      if(!OrderSelect(i, SELECT_BY_POS, MODE_TRADES))
         continue;

      if(OrderSymbol() != Symbol())
         continue;

      if(OrderMagicNumber() != MagicNumber)
         continue;

      if(OrderType() != orderType)
         continue;

      projectedProfitAtStop += CalculateProfitAtTargetPrice(orderType, OrderOpenPrice(), stopLossTarget, OrderLots());
   }

   if(candidateLots > 0.0 && candidateOpenPrice > 0.0)
      projectedProfitAtStop += CalculateProfitAtTargetPrice(orderType, candidateOpenPrice, stopLossTarget, candidateLots);

   return(MathMax(0.0, -projectedProfitAtStop));
}

bool IsBasketRiskWithinLimit(int orderType, double candidateLots, double candidateOpenPrice)
{
   if(MaxBasketRiskPercentPerSide <= 0.0)
      return(true);

   double maxRiskMoney = AccountBalance() * MaxBasketRiskPercentPerSide / 100.0;
   if(maxRiskMoney <= 0.0)
      return(true);

   double projectedRiskMoney = GetProjectedBasketRiskMoney(orderType, candidateLots, candidateOpenPrice);
   if(projectedRiskMoney <= maxRiskMoney + 0.0001)
      return(true);

   Print("Projected basket risk exceeded. Type = ", orderType, ", Risk = ", DoubleToString(projectedRiskMoney, 2), ", Limit = ", DoubleToString(maxRiskMoney, 2));
   return(false);
}

void DeleteBasketLine(string objectName)
{

   if(ObjectFind(0, objectName) >= 0)
      ObjectDelete(0, objectName);
}

void DeleteBasketLines()
{
   DeleteBasketLine(g_buyAverageLineName);
   DeleteBasketLine(g_buyTakeProfitLineName);
   DeleteBasketLine(g_buyStopLossLineName);
   DeleteBasketLine(g_sellAverageLineName);
   DeleteBasketLine(g_sellTakeProfitLineName);
   DeleteBasketLine(g_sellStopLossLineName);
}

void UpdateBasketLine(string objectName, double priceValue, color lineColor, int lineStyle, int lineWidth)
{
   if(ObjectFind(0, objectName) < 0)
   {
      if(!ObjectCreate(0, objectName, OBJ_HLINE, 0, 0, priceValue))
      {
         int errorCode = GetLastError();
         Print("ObjectCreate failed. Name = ", objectName, " Error = ", errorCode);
         ResetLastError();
         return;
      }
   }

   ObjectSetDouble(0, objectName, OBJPROP_PRICE1, priceValue);
   ObjectSetInteger(0, objectName, OBJPROP_COLOR, lineColor);
   ObjectSetInteger(0, objectName, OBJPROP_STYLE, lineStyle);
   ObjectSetInteger(0, objectName, OBJPROP_WIDTH, lineWidth);
   ObjectSetInteger(0, objectName, OBJPROP_BACK, false);
   ObjectSetInteger(0, objectName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, objectName, OBJPROP_SELECTED, false);
   ObjectSetInteger(0, objectName, OBJPROP_HIDDEN, true);
}


string FormatPriceDisplay(double priceValue, bool hasValue)
{
   if(!hasValue)
      return("-");

   return(DoubleToString(priceValue, Digits));
}

string FormatDistanceDisplay(double distanceValue, bool hasValue)
{
   if(!hasValue)
      return("-");

   return(DoubleToString(MathMax(0.0, distanceValue), Digits));
}


void UpdateChartPanel()
{
   int totalOrders = CountOpenPositions();
   int buyCount = 0;
   int sellCount = 0;
   double buyAveragePrice = 0.0;
   double sellAveragePrice = 0.0;
   double buyProfit = 0.0;
   double sellProfit = 0.0;
   double buyStopLoss = 0.0;
   double buyTakeProfit = 0.0;
   double sellStopLoss = 0.0;
   double sellTakeProfit = 0.0;
   bool buyBreakEven = false;
   bool sellBreakEven = false;

   GetBasketStats(OP_BUY, buyCount, buyAveragePrice, buyProfit);
   GetBasketStats(OP_SELL, sellCount, sellAveragePrice, sellProfit);

   bool hasBuyTargets = GetBasketTargetPrices(OP_BUY, buyCount, buyAveragePrice, buyStopLoss, buyTakeProfit, buyBreakEven);
   bool hasSellTargets = GetBasketTargetPrices(OP_SELL, sellCount, sellAveragePrice, sellStopLoss, sellTakeProfit, sellBreakEven);

   if(hasBuyTargets)
   {
      UpdateBasketLine(g_buyTakeProfitLineName, buyTakeProfit, clrDeepSkyBlue, STYLE_DASH, 1);
      UpdateBasketLine(g_buyStopLossLineName, buyStopLoss, clrBlueViolet, STYLE_DOT, 1);
      UpdateBasketLine(g_buyAverageLineName, buyAveragePrice, clrDodgerBlue, STYLE_SOLID, 2);
   }
   else
   {
      DeleteBasketLine(g_buyTakeProfitLineName);
      DeleteBasketLine(g_buyStopLossLineName);
      DeleteBasketLine(g_buyAverageLineName);
   }

   if(hasSellTargets)
   {
      UpdateBasketLine(g_sellTakeProfitLineName, sellTakeProfit, clrTomato, STYLE_DASH, 1);
      UpdateBasketLine(g_sellStopLossLineName, sellStopLoss, clrFireBrick, STYLE_DOT, 1);
      UpdateBasketLine(g_sellAverageLineName, sellAveragePrice, clrIndianRed, STYLE_SOLID, 2);
   }
   else
   {
      DeleteBasketLine(g_sellTakeProfitLineName);
      DeleteBasketLine(g_sellStopLossLineName);
      DeleteBasketLine(g_sellAverageLineName);
   }


   double buyTpDistance = hasBuyTargets ? (buyTakeProfit - Bid) : 0.0;
   double buySlDistance = hasBuyTargets ? (Bid - buyStopLoss) : 0.0;
   double sellTpDistance = hasSellTargets ? (Ask - sellTakeProfit) : 0.0;
   double sellSlDistance = hasSellTargets ? (sellStopLoss - Ask) : 0.0;

   string buyBreakEvenText = hasBuyTargets ? (buyBreakEven ? "是" : "否") : "-";
   string sellBreakEvenText = hasSellTargets ? (sellBreakEven ? "是" : "否") : "-";

   string panel = "RangeScalpEA\n";
   panel += "总单数: " + IntegerToString(totalOrders) + " (多: " + IntegerToString(buyCount) + ", 空: " + IntegerToString(sellCount) + ")\n";
   panel += "多单均价线: " + FormatPriceDisplay(buyAveragePrice, buyCount > 0) + "\n";
   panel += "多单盈亏: " + DoubleToString(buyProfit, 2) + "\n";
   panel += "多单TP/SL: " + FormatPriceDisplay(buyTakeProfit, hasBuyTargets) + " / " + FormatPriceDisplay(buyStopLoss, hasBuyTargets) + "\n";
   panel += "多单离TP/SL: " + FormatDistanceDisplay(buyTpDistance, hasBuyTargets) + " / " + FormatDistanceDisplay(buySlDistance, hasBuyTargets) + " 保本:" + buyBreakEvenText + "\n";
   panel += "空单均价线: " + FormatPriceDisplay(sellAveragePrice, sellCount > 0) + "\n";
   panel += "空单盈亏: " + DoubleToString(sellProfit, 2) + "\n";
   panel += "空单TP/SL: " + FormatPriceDisplay(sellTakeProfit, hasSellTargets) + " / " + FormatPriceDisplay(sellStopLoss, hasSellTargets) + "\n";
   panel += "空单离TP/SL: " + FormatDistanceDisplay(sellTpDistance, hasSellTargets) + " / " + FormatDistanceDisplay(sellSlDistance, hasSellTargets) + " 保本:" + sellBreakEvenText + "\n";
   panel += "合计盈亏: " + DoubleToString(buyProfit + sellProfit, 2) + "\n";
   panel += "强平触发: " + (g_tradingStopped ? "是" : "否");

   Comment(panel);
}


double GetExtremeOpenPrice(int orderType, bool getLowest)
{



   bool found = false;
   double extremePrice = 0.0;

   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      if(!OrderSelect(i, SELECT_BY_POS, MODE_TRADES))
         continue;

      if(OrderSymbol() != Symbol())
         continue;

      if(OrderMagicNumber() != MagicNumber)
         continue;

      if(OrderType() != orderType)
         continue;

      double openPrice = OrderOpenPrice();
      if(!found)
      {
         extremePrice = openPrice;
         found = true;
         continue;
      }

      if(getLowest && openPrice < extremePrice)
         extremePrice = openPrice;

      if(!getLowest && openPrice > extremePrice)
         extremePrice = openPrice;
   }

   if(!found)
      return(0.0);

   return(extremePrice);
}

double GetMinStopDistance()
{
   double stopLevel = MarketInfo(Symbol(), MODE_STOPLEVEL) * Point;
   double freezeLevel = MarketInfo(Symbol(), MODE_FREEZELEVEL) * Point;
   return(MathMax(stopLevel, freezeLevel));
}

double CalculateLots(double stopDistance)
{
   if(stopDistance <= 0.0 || RiskPercentPerOrder <= 0.0)
      return(0.0);

   double riskMoney = AccountBalance() * RiskPercentPerOrder / 100.0;
   double tickValue = MarketInfo(Symbol(), MODE_TICKVALUE);
   double tickSize = MarketInfo(Symbol(), MODE_TICKSIZE);
   double lotStep = MarketInfo(Symbol(), MODE_LOTSTEP);
   double minLot = MarketInfo(Symbol(), MODE_MINLOT);
   double maxLot = MarketInfo(Symbol(), MODE_MAXLOT);

   if(riskMoney <= 0.0 || tickValue <= 0.0 || tickSize <= 0.0 || lotStep <= 0.0)
      return(0.0);

   double moneyPerLot = (stopDistance / tickSize) * tickValue;
   if(moneyPerLot <= 0.0)
      return(0.0);

   double rawLots = riskMoney / moneyPerLot;
   if(rawLots < minLot)
      return(0.0);

   double steppedLots = MathFloor((rawLots / lotStep) + 0.0000001) * lotStep;
   if(steppedLots > maxLot)
      steppedLots = maxLot;

   steppedLots = NormalizeDouble(steppedLots, GetLotDigits());
   if(steppedLots < minLot)
      return(0.0);

   return(steppedLots);
}

int GetLotDigits()
{
   double step = MarketInfo(Symbol(), MODE_LOTSTEP);
   int digitsCount = 0;

   while(step < 1.0 && digitsCount < 8)
   {
      step *= 10.0;
      digitsCount++;
   }

   return(digitsCount);
}
