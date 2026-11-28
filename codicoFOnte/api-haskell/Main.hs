{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE BangPatterns #-}

import Control.Concurrent (forkIO, getNumCapabilities, newEmptyMVar, putMVar, takeMVar)
import Control.Exception (SomeException, catch, finally)
import Control.Monad (forM_, forever, replicateM)
import qualified Data.ByteString.Char8 as C
import qualified Data.ByteString.Lazy.Char8 as BL
import Data.Char (isDigit, isSpace)
import Data.List (isPrefixOf, sortBy)
import qualified Data.Map.Strict as M
import Data.Ord (Down (..), comparing)
import Data.Time.Clock (diffUTCTime, getCurrentTime)
import Network.Socket
import Network.Socket.ByteString (recv, sendAll)
import System.CPUTime (getCPUTime)
import System.Environment (getArgs, lookupEnv)
import Text.Printf (printf)

data Transaction = Transaction
  { txStep :: !Int
  , txType :: !C.ByteString
  , txAmount :: !Double
  , txNameOrig :: !C.ByteString
  , txOldBalOrg :: !Double
  , txNewBalOrg :: !Double
  , txNameDest :: !C.ByteString
  , txIsFraud :: !Int
  }

parseDouble :: C.ByteString -> Maybe Double
parseDouble s =
  case C.readInt s of
    Just (whole, rest) ->
      case C.uncons rest of
        Just ('.', fracStr) ->
          let (!fracVal, !fracLen) = C.foldl' (\(!acc, !len) ch -> if isDigit ch then (acc * 10 + fromIntegral (fromEnum ch - 48), len + 1) else (acc, len)) (0 :: Integer, 0 :: Int) fracStr
           in Just (fromIntegral whole + fromIntegral fracVal / (10.0 ^ fracLen))
        _ -> Just (fromIntegral whole)
    Nothing -> Nothing

parseLine :: BL.ByteString -> Maybe Transaction
parseLine line =
  let strictL = BL.toStrict line
   in case C.split ',' (stripCR strictL) of
        (stepS : tp : amtS : orig : oldOrgS : newOrgS : dest : _oldDst : _newDst : fraudS : _) ->
          case (C.readInt stepS, parseDouble amtS, parseDouble oldOrgS, parseDouble newOrgS, C.readInt fraudS) of
            (Just (st, _), Just amt, Just oldO, Just newO, Just (fr, _)) ->
              Just $ Transaction st tp amt orig oldO newO dest fr
            _ -> Nothing
        _ -> Nothing
  where
    stripCR s
      | not (C.null s) && C.last s == '\r' = C.init s
      | otherwise = s

streamTransactions :: FilePath -> Maybe Int -> IO [Transaction]
streamTransactions path mLimit = do
  raw <- BL.readFile path
  let ls0 = drop 1 (BL.lines raw)
      ls = case mLimit of
        Just n -> take n ls0
        Nothing -> ls0
  return [tx | l <- ls, Just tx <- [parseLine l]]

txToJson :: Transaction -> C.ByteString
txToJson t =
  C.concat
    [ "{\"step\":", C.pack (show (txStep t))
    , ",\"type\":\"", txType t, "\""
    , ",\"amount\":", fmtDouble (txAmount t)
    , ",\"name_orig\":\"", txNameOrig t, "\""
    , ",\"old_balance_org\":", fmtDouble (txOldBalOrg t)
    , ",\"new_balance_orig\":", fmtDouble (txNewBalOrg t)
    , ",\"name_dest\":\"", txNameDest t, "\""
    , ",\"is_fraud\":", C.pack (show (txIsFraud t)), "}"
    ]

fmtDouble :: Double -> C.ByteString
fmtDouble d = C.pack (printf "%.2f" d)

parseQueryParams :: C.ByteString -> [(C.ByteString, C.ByteString)]
parseQueryParams qs =
  [ (k, C.drop 1 v)
  | pair <- C.split '&' qs
  , not (C.null pair)
  , let (k, v) = C.break (== '=') pair
  ]

getParamInt :: C.ByteString -> Int -> Int -> Int -> [(C.ByteString, C.ByteString)] -> Int
getParamInt key def minV maxV params =
  case lookup key params of
    Just v | not (C.null v) && C.all isDigit v ->
      case C.readInt v of
        Just (n, _) -> max minV (min maxV n)
        Nothing -> def
    _ -> def

insertTopN :: Int -> [Transaction] -> Transaction -> [Transaction]
insertTopN n top t =
  if length top < n
    then sortBy (comparing (Down . txAmount)) (t : top)
    else
      let minTop = last top
       in if txAmount t > txAmount minTop
            then take n (sortBy (comparing (Down . txAmount)) (t : top))
            else top

htmlLayout :: C.ByteString -> Int -> C.ByteString -> C.ByteString
htmlLayout title cnt bodyHtml =
  C.concat
    [ "<!DOCTYPE html><html lang=\"pt-BR\"><head><meta charset=\"UTF-8\"><title>"
    , title
    , " — Haskell SSR</title><style>"
    , "body{font-family:sans-serif;background:#0f172a;color:#f8fafc;margin:24px;}"
    , ".wrap{max-width:1050px;margin:0 auto;}"
    , "header{display:flex;justify-content:space-between;align-items:center;border-bottom:1px solid #334155;padding-bottom:12px;margin-bottom:16px;}"
    , ".badge{background:#1d4ed8;padding:6px 12px;border-radius:999px;font-size:13px;font-weight:bold;}"
    , "nav{display:flex;gap:8px;flex-wrap:wrap;margin-bottom:16px;}"
    , "nav a,button{background:#38bdf8;color:#0f172a;text-decoration:none;padding:7px 12px;border-radius:6px;font-weight:bold;font-size:13px;border:none;cursor:pointer;}"
    , ".card{background:#1e293b;border:1px solid #334155;border-radius:8px;padding:16px;margin-bottom:16px;}"
    , "form{display:inline-flex;gap:6px;align-items:center;margin-right:12px;}"
    , "input{background:#0f172a;color:#f8fafc;border:1px solid #334155;padding:5px 8px;border-radius:4px;width:75px;}"
    , "table{width:100%;border-collapse:collapse;font-size:13px;margin-top:8px;}"
    , "th,td{text-align:left;padding:7px 8px;border-bottom:1px solid #334155;}"
    , "th{color:#94a3b8;}.fraud{color:#ef4444;font-weight:bold;}"
    , ".kpis{display:grid;grid-template-columns:repeat(auto-fit,minmax(160px,1fr));gap:10px;}"
    , ".kpi{background:#0f172a;border:1px solid #334155;border-radius:6px;padding:10px;}"
    , ".kpi small{color:#94a3b8;display:block;}.kpi strong{font-size:18px;}"
    , "</style></head><body><div class=\"wrap\"><header><div>"
    , "<h2 style=\"margin:0\">Sistema Financeiro PaySim (SSR Puro)</h2>"
    , "<small style=\"color:#94a3b8\">Dataset completo em streaming sem JavaScript</small></div>"
    , "<span class=\"badge\">Haskell / GHC &bull; ", C.pack (show cnt), " registros</span></header>"
    , "<nav><a href=\"/\">Estatísticas</a><a href=\"/ui/transactions?offset=0&limit=20\">Transações</a>"
    , "<a href=\"/ui/by-category\">Por Tipo</a><a href=\"/ui/top?n=10\">Top 10</a>"
    , "<a href=\"/ui/report\">Relatório Completo</a></nav>"
    , "<div class=\"card\">"
    , "<form action=\"/ui/transactions\" method=\"get\">Offset: <input type=\"number\" name=\"offset\" value=\"0\" min=\"0\"> Limit: <input type=\"number\" name=\"limit\" value=\"20\" min=\"1\" max=\"200\"> <button type=\"submit\">Consultar</button></form>"
    , "<form action=\"/ui/filter\" method=\"get\">Step início: <input type=\"number\" name=\"start_step\" value=\"1\" min=\"1\"> Step fim: <input type=\"number\" name=\"end_step\" value=\"168\" min=\"1\"> <button type=\"submit\">Filtrar Horas</button></form>"
    , "<form action=\"/ui/top\" method=\"get\">Top N: <input type=\"number\" name=\"n\" value=\"10\" min=\"1\" max=\"100\"> <button type=\"submit\">Maiores</button></form>"
    , "</div>", bodyHtml, "</div></body></html>"
    ]

htmlTxTable :: C.ByteString -> [Transaction] -> C.ByteString
htmlTxTable title items =
  let row t = C.concat
        [ "<tr><td>", C.pack (show (txStep t)), "</td><td>", txType t
        , "</td><td>R$ ", fmtDouble (txAmount t), "</td><td>", txNameOrig t
        , "</td><td>", fmtDouble (txOldBalOrg t), "</td><td>", fmtDouble (txNewBalOrg t)
        , "</td><td>", txNameDest t
        , "</td><td class=\"", if txIsFraud t == 1 then "fraud" else "", "\">"
        , if txIsFraud t == 1 then "SIM" else "Não", "</td></tr>"
        ]
   in C.concat
        [ "<div class=\"card\"><h3>", title, "</h3><table><thead><tr>"
        , "<th>Step (h)</th><th>Tipo</th><th>Valor</th><th>Origem</th><th>Saldo Ant.</th><th>Saldo Novo</th><th>Destino</th><th>Fraude</th>"
        , "</tr></thead><tbody>", C.concat (map row items), "</tbody></table></div>"
        ]

handleRequest :: FilePath -> Maybe Int -> C.ByteString -> IO (C.ByteString, C.ByteString, C.ByteString)
handleRequest pathFile mLimit reqLine = do
  let parts = C.words reqLine
      (method, rawTarget) = case parts of
        (m : p : _) -> (m, p)
        _ -> ("GET", "/")
      (path, rawQs) = C.break (== '?') rawTarget
      qs = C.drop 1 rawQs
      params = parseQueryParams qs
      jsonOk b = return ("200 OK", "application/json", b)
      htmlOk t cnt b = return ("200 OK", "text/html; charset=utf-8", htmlLayout t cnt b)
  if method /= "GET"
    then return ("404 Not Found", "application/json", "{\"error\":\"Not Found\"}")
    else do
      txs <- streamTransactions pathFile mLimit
      let totalRecs = maybe 6362620 id mLimit
      case path of
        "/" -> do
          let stepFn (!c, !s, !sd, !fc, !mn, !mx) t =
                let !a = txAmount t; !d = txOldBalOrg t - txNewBalOrg t
                 in (c + 1, s + a, sd + d, fc + txIsFraud t, if c == 0 || a < mn then a else mn, if c == 0 || a > mx then a else mx)
              (cnt, sumAmt, sumDelta, fraudCnt, _, maxV) = foldl' stepFn (0 :: Int, 0.0, 0.0, 0 :: Int, 0.0, 0.0) txs
              avg = if cnt > 0 then sumAmt / fromIntegral cnt else 0.0
              avgDelta = if cnt > 0 then sumDelta / fromIntegral cnt else 0.0
              body = C.concat
                [ "<div class=\"card\"><h3>Estatísticas Gerais</h3><div class=\"kpis\">"
                , "<div class=\"kpi\"><small>Total de Registros</small><strong>", C.pack (show cnt), "</strong></div>"
                , "<div class=\"kpi\"><small>Volume Total</small><strong>R$ ", fmtDouble sumAmt, "</strong></div>"
                , "<div class=\"kpi\"><small>Média por Transação</small><strong>R$ ", fmtDouble avg, "</strong></div>"
                , "<div class=\"kpi\"><small>Delta Médio Saldo Orig.</small><strong>R$ ", fmtDouble avgDelta, "</strong></div>"
                , "<div class=\"kpi\"><small>Maior Transação</small><strong>R$ ", fmtDouble maxV, "</strong></div>"
                , "<div class=\"kpi\"><small>Fraudes Detectadas</small><strong class=\"fraud\">", C.pack (show fraudCnt), "</strong></div>"
                , "</div></div>"
                ]
          htmlOk "Estatísticas" cnt body
        "/ui/transactions" -> do
          let off = getParamInt "offset" 0 0 10000000 params
              lim = getParamInt "limit" 20 1 200 params
              items = take lim (drop off txs)
              title = C.concat ["Transações (offset=", C.pack (show off), ", limit=", C.pack (show lim), ")"]
          htmlOk "Transações" totalRecs (htmlTxTable title items)
        "/ui/filter" -> do
          let startS = getParamInt "start_step" 1 1 100000 params
              endS = getParamInt "end_step" 168 1 100000 params
              stepFn (!cnt, !tot, !samp) t =
                if txStep t >= startS && txStep t <= endS
                  then let !samp' = if cnt < 50 then t : samp else samp in (cnt + 1, tot + txAmount t, samp')
                  else (cnt, tot, samp)
              (cnt, tot, sampRev) = foldl' stepFn (0 :: Int, 0.0 :: Double, []) txs
              summary = C.concat
                [ "<div class=\"card\"><h3>Filtro por Período (", C.pack (show startS), "h a ", C.pack (show endS), "h)</h3>"
                , "<p>Encontradas: <strong>", C.pack (show cnt), "</strong> | Volume: <strong>R$ ", fmtDouble tot, "</strong> (mostrando até 50)</p></div>"
                ]
          htmlOk "Filtro" cnt (C.concat [summary, htmlTxTable "Amostra do Período" (reverse sampRev)])
        "/ui/by-category" -> do
          let grouped = foldl' (\m t -> M.insertWith (\(c1, s1, f1) (c2, s2, f2) -> let !c = c1 + c2; !s = s1 + s2; !f = f1 + f2 in (c, s, f)) (txType t) (1 :: Int, txAmount t, txIsFraud t) m) M.empty txs
              sorted = sortBy (comparing (\(_, (_, s, _)) -> Down s)) (M.toList grouped)
              row (tp, (c, tot, fc)) = C.concat
                [ "<tr><td>", tp, "</td><td>", C.pack (show c), "</td><td>R$ ", fmtDouble tot
                , "</td><td>R$ ", fmtDouble (tot / fromIntegral c), "</td><td class=\"", if fc > 0 then "fraud" else "", "\">", C.pack (show fc), "</td></tr>"
                ]
              body = C.concat
                [ "<div class=\"card\"><h3>Agrupamento por Tipo de Operação</h3><table><thead>"
                , "<tr><th>Tipo</th><th>Quantidade</th><th>Total</th><th>Média</th><th>Fraudes</th></tr></thead><tbody>"
                , C.concat (map row sorted), "</tbody></table></div>"
                ]
          htmlOk "Por Tipo" totalRecs body
        "/ui/top" -> do
          let n = getParamInt "n" 10 1 100 params
              topN = foldl' (insertTopN n) [] txs
          htmlOk "Top Transações" totalRecs (htmlTxTable (C.concat ["Top ", C.pack (show n), " Maiores Transações"]) topN)
        "/ui/report" -> do
          let stepFn (!c, !s, !fc, !types, !days, !top) t =
                let !a = txAmount t
                    !types' = M.insertWith (\(c1, s1) (c2, s2) -> let !cc = c1 + c2; !ss = s1 + s2 in (cc, ss)) (txType t) (1 :: Int, a) types
                    !day = ((txStep t - 1) `div` 24) + 1
                    !days' = M.insertWith (+) day a days
                    !top' = insertTopN 5 top t
                 in (c + 1, s + a, fc + txIsFraud t, types', days', top')
              (cnt, sumAmt, fraudCnt, typesMap, daysMap, top5) = foldl' stepFn (0 :: Int, 0.0, 0 :: Int, M.empty, M.empty, []) txs
              sortedTypes = sortBy (comparing (Down . snd . snd)) (M.toList typesMap)
              typeRow (tp, (c, tot)) = C.concat ["<tr><td>", tp, "</td><td>", C.pack (show c), "</td><td>R$ ", fmtDouble tot, "</td></tr>"]
              body = C.concat
                [ "<div class=\"card\"><h3>Relatório Financeiro Consolidado</h3><div class=\"kpis\">"
                , "<div class=\"kpi\"><small>Total</small><strong>", C.pack (show cnt), "</strong></div>"
                , "<div class=\"kpi\"><small>Volume</small><strong>R$ ", fmtDouble sumAmt, "</strong></div>"
                , "<div class=\"kpi\"><small>Fraudes</small><strong class=\"fraud\">", C.pack (show fraudCnt), "</strong></div>"
                , "<div class=\"kpi\"><small>Dias Simulados</small><strong>", C.pack (show (M.size daysMap)), "</strong></div>"
                , "</div><h4>Por Tipo</h4><table><thead><tr><th>Tipo</th><th>Qtde</th><th>Total</th></tr></thead><tbody>"
                , C.concat (map typeRow sortedTypes), "</tbody></table></div>"
                , htmlTxTable "Top 5 Maiores Transações" top5
                ]
          htmlOk "Relatório" cnt body
        "/health" ->
          jsonOk (C.concat ["{\"status\":\"ok\",\"records\":", C.pack (show (length txs)), "}"])
        "/transactions" -> do
          let off = getParamInt "offset" 0 0 10000000 params
              lim = getParamInt "limit" 50 1 500 params
              items = take lim (drop off txs)
              body = C.concat
                [ "{\"offset\":", C.pack (show off), ",\"limit\":", C.pack (show lim)
                , ",\"count\":", C.pack (show (length items)), ",\"data\":[", C.intercalate "," (map txToJson items), "]}"
                ]
          jsonOk body
        "/transactions/stats" -> do
          let stepFn (!c, !s, !sd, !fc, !mn, !mx) t =
                let !a = txAmount t; !d = txOldBalOrg t - txNewBalOrg t
                 in (c + 1, s + a, sd + d, fc + txIsFraud t, if c == 0 || a < mn then a else mn, if c == 0 || a > mx then a else mx)
              (cnt, sumAmt, sumDelta, fraudCnt, minV, maxV) = foldl' stepFn (0 :: Int, 0.0, 0.0, 0 :: Int, 0.0, 0.0) txs
              avg = if cnt > 0 then sumAmt / fromIntegral cnt else 0.0
              avgDelta = if cnt > 0 then sumDelta / fromIntegral cnt else 0.0
              body = C.concat
                [ "{\"total_count\":", C.pack (show cnt), ",\"total_amount\":", fmtDouble sumAmt
                , ",\"average_amount\":", fmtDouble avg, ",\"average_origin_balance_delta\":", fmtDouble avgDelta
                , ",\"fraud_count\":", C.pack (show fraudCnt), ",\"min_amount\":", fmtDouble minV
                , ",\"max_amount\":", fmtDouble maxV, "}"
                ]
          jsonOk body
        _ -> return ("404 Not Found", "application/json", "{\"error\":\"Not Found\"}")

foldl' :: (b -> a -> b) -> b -> [a] -> b
foldl' f z0 xs = lgo z0 xs
  where
    lgo !z [] = z
    lgo !z (x : xs') = lgo (f z x) xs'

serveClient :: FilePath -> Socket -> IO ()
serveClient pathFile conn = (`finally` close conn) $ do
  msg <- recv conn 4096 `catch` (\(_ :: SomeException) -> return C.empty)
  if C.null msg
    then return ()
    else do
      let firstLine = case C.lines msg of
            (l : _) -> l
            [] -> ""
      (status, ctype, body) <- handleRequest pathFile Nothing firstLine
      let resp = C.concat
            [ "HTTP/1.1 ", status, "\r\n"
            , "Content-Type: ", ctype, "\r\n"
            , "Content-Length: ", C.pack (show (C.length body)), "\r\n"
            , "Connection: close\r\n\r\n"
            , body
            ]
      sendAll conn resp `catch` (\(_ :: SomeException) -> return ())

readRaplUj :: IO (Maybe Integer)
readRaplUj =
  ( do
      s <- readFile "/sys/class/powercap/intel-rapl:0/energy_uj"
      case reads (dropWhile isSpace s) of
        [(v, _)] -> return (Just v)
        _ -> return Nothing
  )
    `catch` (\(_ :: SomeException) -> return Nothing)

readProcRssMb :: IO Double
readProcRssMb =
  ( do
      s <- readFile "/proc/self/status"
      case filter ("VmRSS:" `isPrefixOf`) (lines s) of
        (l : _) ->
          let kb = read (words l !! 1) :: Double
           in return (kb / 1024.0)
        [] -> return 0.0
  )
    `catch` (\(_ :: SomeException) -> return 0.0)

executeBenchOp :: FilePath -> Maybe Int -> Int -> IO Int
executeBenchOp pathFile mLimit opIdx = do
  let req = case opIdx of
        0 -> "GET / HTTP/1.1"
        1 -> "GET /ui/transactions?offset=0&limit=20 HTTP/1.1"
        2 -> "GET /ui/filter?start_step=1&end_step=168 HTTP/1.1"
        3 -> "GET /ui/by-category HTTP/1.1"
        4 -> "GET /ui/top?n=10 HTTP/1.1"
        _ -> "GET /ui/report HTTP/1.1"
  (_, _, body) <- handleRequest pathFile mLimit req
  return $! C.length body

runBenchmark :: FilePath -> FilePath -> FilePath -> IO ()
runBenchmark datasetPath outPath opOutPath = do
  let scales = [("100k", Just 100000), ("1M", Just 1000000), ("3M", Just 3000000), ("6.36M", Nothing)] :: [(String, Maybe Int)]
      totalReqs = 12 :: Int
      concurrency = 6 :: Int
      reps = 3 :: Int
      tdpWatts = 45.0 :: Double
      idleWatts = 8.0 :: Double
  numCores <- getNumCapabilities
  _ <- executeBenchOp datasetPath (Just 100000) 0
  scaleLines <- fmap concat $ mapM (\(label, mLimit) ->
    mapM (\rep -> do
      putStrLn $ "[HASKELL] escala=" ++ label ++ " | rep=" ++ show rep ++ "/" ++ show reps ++ " | reqs=" ++ show totalReqs
      raplStart <- readRaplUj
      cpuStart <- getCPUTime
      tStart <- getCurrentTime
      let chunkSize = totalReqs `div` concurrency
      dones <- replicateM concurrency newEmptyMVar
      forM_ (zip [0 .. concurrency - 1] dones) $ \(w, mv) -> forkIO $ do
        let startIdx = w * chunkSize
            endIdx = if w == concurrency - 1 then totalReqs - 1 else startIdx + chunkSize - 1
        rssLocal <- mapM (\i -> do
          !len <- executeBenchOp datasetPath mLimit (i `mod` 6)
          len `seq` readProcRssMb
          ) [startIdx .. endIdx]
        putMVar mv (maximum (0.0 : rssLocal))
      peakRssList <- mapM takeMVar dones
      tEnd <- getCurrentTime
      cpuEnd <- getCPUTime
      raplEnd <- readRaplUj
      rssNow <- readProcRssMb
      let elapsedS = max (realToFrac (diffUTCTime tEnd tStart) :: Double) 1.0e-6
          cpuTimeS = max (fromIntegral (cpuEnd - cpuStart) / 1.0e12) 0.0
          cpuPctMulticore = (cpuTimeS / elapsedS) * 100.0
          cpuPctNorm = min (cpuPctMulticore / fromIntegral numCores) 100.0
          peakRssMb = maximum (rssNow : peakRssList)
          rps = fromIntegral totalReqs / elapsedS
          (energyJ, src) = case (raplStart, raplEnd) of
            (Just r1, Just r2) | r2 >= r1 -> (fromIntegral (r2 - r1) / 1000000.0, "rapl" :: String)
            _ ->
              let pW = idleWatts + (tdpWatts - idleWatts) * (cpuPctNorm / 100.0)
               in (pW * elapsedS, "tdp_model" :: String)
          edp = energyJ * elapsedS
          line = printf "haskell|%s|%d|%.4f|%.2f|%.2f|%.2f|%.2f|%.2f|%s"
                   label rep elapsedS rps cpuPctMulticore peakRssMb energyJ edp src
      putStrLn $ "  -> " ++ line
      return line
      ) [1 .. reps]
    ) scales
  appendFile outPath (unlines scaleLines)
  let ops = [("paginacao", 1), ("filtro_step", 2), ("por_tipo", 3), ("estatisticas", 0), ("top_10", 4), ("relatorio", 5)] :: [(String, Int)]
  opLines <- mapM (\(opName, opIdx) -> do
    putStrLn $ "[HASKELL] op=" ++ opName ++ " (6.36M)"
    raplStart <- readRaplUj
    cpuStart <- getCPUTime
    tStart <- getCurrentTime
    !len <- executeBenchOp datasetPath Nothing opIdx
    rssNow <- len `seq` readProcRssMb
    tEnd <- getCurrentTime
    cpuEnd <- getCPUTime
    raplEnd <- readRaplUj
    let elapsedS = max (realToFrac (diffUTCTime tEnd tStart) :: Double) 1.0e-6
        cpuTimeS = max (fromIntegral (cpuEnd - cpuStart) / 1.0e12) 0.0
        cpuPctMulticore = (cpuTimeS / elapsedS) * 100.0
        cpuPctNorm = min (cpuPctMulticore / fromIntegral numCores) 100.0
        (energyJ, _) = case (raplStart, raplEnd) of
          (Just r1, Just r2) | r2 >= r1 -> (fromIntegral (r2 - r1) / 1000000.0, "rapl" :: String)
          _ ->
            let pW = idleWatts + (tdpWatts - idleWatts) * (cpuPctNorm / 100.0)
             in (pW * elapsedS, "tdp_model" :: String)
        edp = energyJ * elapsedS
        line = printf "haskell|%s|%.4f|%.2f|%.2f|%.2f|%.2f"
                 opName elapsedS cpuPctMulticore rssNow energyJ edp
    putStrLn $ "  -> " ++ line
    return line
    ) ops
  appendFile opOutPath (unlines opLines)
  putStrLn $ "[HASKELL] Concluido: " ++ outPath ++ " e " ++ opOutPath

main :: IO ()
main = do
  args <- getArgs
  envPath <- lookupEnv "DATASET_PATH"
  let defaultPath = "../../dataset/archive/PS_20174392719_1491204439457_log.csv"
      path = maybe defaultPath id envPath
  if "--benchmark" `elem` args
    then runBenchmark path "../monitor/results.txt" "../monitor/results_ops.txt"
    else do
      envPort <- lookupEnv "PORT"
      let portStr = maybe "4000" id envPort
      putStrLn $ "Haskell API (streaming 6.36M PaySim) listening on port " ++ portStr ++ "..."
      let hints = defaultHints { addrFlags = [AI_PASSIVE], addrSocketType = Stream }
      addr : _ <- getAddrInfo (Just hints) (Just "127.0.0.1") (Just portStr)
      sock <- openSocket addr
      setSocketOption sock ReuseAddr 1
      bind sock (addrAddress addr)
      listen sock 1024
      forever $ do
        (conn, _peer) <- accept sock
        _ <- forkIO $ serveClient path conn
        return ()
