# Batch APIs (50% of the standard price, results within 24 hours) for 23_full_classification.R. Needs httr2, jsonlite,
# Provenance: COMM_5500_Project-Analysis scripts/batch.R (commit cfa247e), brought here on 11 Dec 2026. Unchanged apart from
# paths (one working folder, work_root, in place of source_root), script numbers and file names.
# curl and scripts/llm.R (the same request body as model selection sends, so the full run asks exactly what was tested).
#
#   OpenAI     upload a JSONL file (purpose batch), POST /v1/batches (endpoint /v1/chat/completions, 24h); poll
#              GET /v1/batches/{id}; results from the output file, errors from the error file. Max 50,000
#              requests and 200 MB per batch.
#   Anthropic  POST /v1/messages/batches with the requests in the body; poll GET .../{id} until processing_status is
#              ended; results from results_url. Max 100,000 requests and 256 MB per batch.
#   Gemini     the native Batch API (its OpenAI-compatible batch endpoint does not take json_schema outputs): upload
#              a JSONL file of {"key", "request"} lines with the File API (resumable upload), POST
#              models/{model}:batchGenerateContent; poll GET batches/{id}; results file of {"key", "response"} lines.
#              Structured output as generationConfig.responseMimeType + responseJsonSchema. Max file 2 GB; jobs
#              still pending or running after 48 hours expire.
#   mock       tests only: "completes" at once with answers made up from the text, no network
#
# make_batch_client(repo, spec, client) returns:
#   line(m, it)                 one request as a JSONL line (custom_id / key = the text's id)
#   submit(m, file, label)      upload and create the batch; returns list(batch_id, input_file)
#   status(m, batch_id)         list(state = running | done | failed | expired | cancelled, counts, output, error, raw)
#   download(m, st, dest)       writes the provider's results (and errors) as JSONL to dest
#   read_results(m, path)       tibble: id, ok, content, error, stop, input_tokens, cached_tokens, output_tokens,
#                               reasoning_tokens (one row per result line)

`%||%` <- function(a, b) if (is.null(a) || length(a) == 0) b else a

make_batch_client <- function(repo, spec, client) {
  gem_base <- "https://generativelanguage.googleapis.com"

  req_for <- function(m, url) {
    req <- request(url)
    req <- switch(m$provider,
                  anthropic = req_headers(req, `x-api-key` = client$key_of("anthropic"), `anthropic-version` = "2023-06-01"),
                  gemini = req_headers(req, `x-goog-api-key` = client$key_of("gemini")),
                  req_auth_bearer_token(req, client$key_of(m$provider)))
    req |> req_timeout(3600) |>
      req_retry(max_tries = 6, retry_on_failure = TRUE, backoff = function(i) min(120, 5 * 2^(i - 1)),
                is_transient = function(resp) resp_status(resp) %in% c(408, 429, 500, 502, 503, 504, 529)) |>
      req_error(body = function(resp) {
        b <- tryCatch(resp_body_json(resp), error = function(e) NULL)
        msg <- b$error$message %||% tryCatch(substr(resp_body_string(resp), 1, 500), error = function(e) "")
        paste(m$provider, "API:", msg)
      })
  }

  # The Gemini request: the same prompt, text and schema as the OpenAI-compatible call that model selection made
  gemini_request <- function(m, it) {
    gc <- list(responseMimeType = "application/json", responseJsonSchema = spec$schema_json,
               maxOutputTokens = as.integer(m$max_tokens))
    if (nzchar(m$temperature)) gc$temperature <- as.numeric(m$temperature)
    if (nzchar(m$reasoning_effort)) gc$thinkingConfig <- list(thinkingLevel = m$reasoning_effort)
    list(systemInstruction = list(parts = list(list(text = spec$prompt))),
         contents = list(list(role = "user", parts = list(list(text = client$user_message(it))))),
         generationConfig = gc)
  }

  line <- function(m, it) {
    x <- switch(m$provider,
      openai = list(custom_id = it$id, method = "POST", url = "/v1/chat/completions", body = client$build_body(m, it)$body),
      anthropic = list(custom_id = it$id, params = client$build_body(m, it)$body),
      gemini = list(key = it$id, request = gemini_request(m, it)),
      mock = list(custom_id = it$id, text = it$text),
      stop("No batch API for provider ", m$provider))
    as.character(toJSON(x, auto_unbox = TRUE, null = "null", json_verbatim = TRUE))
  }

  submit <- function(m, file, label) {
    if (m$provider == "openai") {
      up <- req_for(m, "https://api.openai.com/v1/files") |>
        req_body_multipart(purpose = "batch", file = curl::form_file(file, type = "application/jsonl")) |>
        req_perform() |> resp_body_json()
      b <- req_for(m, "https://api.openai.com/v1/batches") |>
        req_body_json(list(input_file_id = up$id, endpoint = "/v1/chat/completions", completion_window = "24h",
                           metadata = list(description = label))) |>
        req_perform() |> resp_body_json()
      return(list(batch_id = b$id, input_file = up$id))
    }
    if (m$provider == "anthropic") {          # the requests go in the body: {"requests": [<the lines>]}
      body <- paste0('{"requests":[', paste(readLines(file, warn = FALSE, encoding = "UTF-8"), collapse = ","), "]}")
      b <- req_for(m, "https://api.anthropic.com/v1/messages/batches") |>
        req_body_raw(body, type = "application/json") |> req_perform() |> resp_body_json()
      return(list(batch_id = b$id, input_file = NA_character_))
    }
    if (m$provider == "gemini") {             # resumable upload, then the batch job
      size <- file.size(file)
      start <- req_for(m, paste0(gem_base, "/upload/v1beta/files")) |>
        req_headers(`X-Goog-Upload-Protocol` = "resumable", `X-Goog-Upload-Command` = "start",
                    `X-Goog-Upload-Header-Content-Length` = format(size, scientific = FALSE),
                    `X-Goog-Upload-Header-Content-Type` = "application/jsonl") |>
        req_body_json(list(file = list(display_name = label))) |> req_perform()
      upload_url <- resp_header(start, "x-goog-upload-url")
      if (is.null(upload_url)) stop("Gemini: no upload URL in the response to the upload request")
      up <- req_for(m, upload_url) |>
        req_headers(`X-Goog-Upload-Offset` = "0", `X-Goog-Upload-Command` = "upload, finalize") |>
        req_body_file(file, type = "application/jsonl") |> req_perform() |> resp_body_json()
      fname <- up$file$name %||% up$name
      b <- req_for(m, sprintf("%s/v1beta/models/%s:batchGenerateContent", gem_base, m$api_model)) |>
        req_body_json(list(batch = list(display_name = label, input_config = list(file_name = fname)))) |>
        req_perform() |> resp_body_json()
      return(list(batch_id = b$name, input_file = fname))
    }
    if (m$provider == "mock") return(list(batch_id = paste0("mock_", basename(file)), input_file = normalizePath(file)))
    stop("No batch API for provider ", m$provider)
  }

  status <- function(m, batch_id) {
    if (m$provider == "openai") {
      b <- req_for(m, paste0("https://api.openai.com/v1/batches/", batch_id)) |> req_perform() |> resp_body_json()
      state <- switch(b$status, completed = "done", failed = "failed", expired = "expired",
                      cancelled = "cancelled", cancelling = "running", "running")
      if (state == "expired" && !is.null(b$output_file_id)) state <- "done"          # partial results: collect them
      return(list(state = state, counts = b$request_counts, output = b$output_file_id, error = b$error_file_id,
                  message = paste(vapply(b$errors$data %||% list(), function(e) e$message %||% "", ""), collapse = "; "),
                  raw = b$status))
    }
    if (m$provider == "anthropic") {
      b <- req_for(m, paste0("https://api.anthropic.com/v1/messages/batches/", batch_id)) |> req_perform() |> resp_body_json()
      state <- if (identical(b$processing_status, "ended")) "done" else "running"
      return(list(state = state, counts = b$request_counts, output = b$results_url, error = NULL, message = "",
                  raw = b$processing_status))
    }
    if (m$provider == "gemini") {
      b <- req_for(m, sprintf("%s/v1beta/%s", gem_base, batch_id)) |> req_perform() |> resp_body_json()
      raw <- b$metadata$state %||% b$state %||% if (isTRUE(b$done)) "SUCCEEDED" else "RUNNING"
      state <- if (grepl("SUCCEEDED$", raw)) "done" else if (grepl("FAILED$", raw)) "failed" else
               if (grepl("EXPIRED$", raw)) "expired" else if (grepl("CANCELLED$", raw)) "cancelled" else "running"
      out <- b$response$responsesFile %||% b$metadata$output$responsesFile %||% b$output$responsesFile %||%
             b$dest$fileName %||% b$metadata$dest$fileName
      if (state == "expired" && !is.null(out)) state <- "done"
      return(list(state = state, counts = b$metadata$batchStats %||% b$batchStats, output = out, error = NULL,
                  message = b$error$message %||% "", raw = raw))
    }
    if (m$provider == "mock") return(list(state = "done", counts = NULL, output = sub("^mock_", "", batch_id),
                                          error = NULL, message = "", raw = "mock"))
    stop("No batch API for provider ", m$provider)
  }

  download <- function(m, st, dest, input_file = NULL) {
    if (m$provider == "openai") {
      fetch <- function(id) req_for(m, sprintf("https://api.openai.com/v1/files/%s/content", id)) |> req_perform() |>
        resp_body_raw()
      con <- file(dest, "wb")
      if (!is.null(st$output)) writeBin(fetch(st$output), con)
      if (!is.null(st$error)) writeBin(fetch(st$error), con)
      close(con)
    } else if (m$provider == "anthropic") {
      req_for(m, st$output) |> req_perform(path = dest)
    } else if (m$provider == "gemini") {
      if (is.null(st$output)) stop("Gemini batch finished without a results file (", st$raw, ")")
      req_for(m, sprintf("%s/download/v1beta/%s:download?alt=media", gem_base, st$output)) |> req_perform(path = dest)
    } else if (m$provider == "mock") {
      lines <- readLines(input_file, warn = FALSE, encoding = "UTF-8")
      writeLines(vapply(lines, function(l) {
        x <- fromJSON(l)
        as.character(toJSON(list(custom_id = x$custom_id, content = mock_answer(x$text)), auto_unbox = TRUE, null = "null"))
      }, ""), dest, useBytes = TRUE)
    }
    invisible(dest)
  }

  read_results <- function(m, path) {
    lines <- readLines(path, warn = FALSE, encoding = "UTF-8")
    lines <- lines[nzchar(trimws(lines))]
    rows <- lapply(lines, function(l) {
      x <- tryCatch(fromJSON(l, simplifyVector = FALSE), error = function(e) NULL)
      if (is.null(x)) return(NULL)
      empty <- list(ok = FALSE, content = NA_character_, error = NA_character_, stop = NA_character_,
                    input_tokens = NA_real_, cached_tokens = NA_real_, output_tokens = NA_real_, reasoning_tokens = NA_real_)
      if (m$provider == "openai") {
        r <- empty; r$id <- x$custom_id
        if (!is.null(x$error) || is.null(x$response) || (x$response$status_code %||% 0) >= 400) {
          r$error <- x$error$message %||% x$response$body$error$message %||% paste("HTTP", x$response$status_code %||% "?")
        } else {
          ch <- x$response$body$choices[[1]]; u <- x$response$body$usage
          r$ok <- TRUE; r$content <- ch$message$content %||% ""; r$stop <- ch$finish_reason %||% NA_character_
          r$input_tokens <- u$prompt_tokens %||% NA_real_; r$output_tokens <- u$completion_tokens %||% NA_real_
          r$cached_tokens <- u$prompt_tokens_details$cached_tokens %||% 0
          r$reasoning_tokens <- u$completion_tokens_details$reasoning_tokens %||% NA_real_
        }
      } else if (m$provider == "anthropic") {
        r <- empty; r$id <- x$custom_id
        if (!identical(x$result$type, "succeeded")) {
          r$error <- x$result$error$error$message %||% x$result$error$message %||% x$result$type
        } else {
          msg <- x$result$message; u <- msg$usage
          r$ok <- TRUE
          r$content <- paste(vapply(Filter(function(p) identical(p$type, "text"), msg$content), function(p) p$text, ""), collapse = "")
          r$stop <- msg$stop_reason %||% NA_character_
          r$input_tokens <- sum(unlist(u[c("input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens")]), na.rm = TRUE)
          r$cached_tokens <- u$cache_read_input_tokens %||% 0; r$output_tokens <- u$output_tokens %||% NA_real_
        }
      } else if (m$provider == "gemini") {
        r <- empty; r$id <- x$key %||% x$metadata$key
        resp <- x$response
        cand <- resp$candidates[[1]]
        if (is.null(resp) || is.null(cand)) {
          r$error <- x$error$message %||% x$status$message %||% resp$promptFeedback$blockReason %||% "no response"
        } else {
          parts <- Filter(function(p) !isTRUE(p$thought) && !is.null(p$text), cand$content$parts %||% list())
          u <- resp$usageMetadata
          r$ok <- TRUE; r$content <- paste(vapply(parts, function(p) p$text, ""), collapse = "")
          r$stop <- cand$finishReason %||% NA_character_
          r$input_tokens <- u$promptTokenCount %||% NA_real_; r$cached_tokens <- u$cachedContentTokenCount %||% 0
          r$output_tokens <- sum(c(u$candidatesTokenCount, u$thoughtsTokenCount), na.rm = TRUE)
          r$reasoning_tokens <- u$thoughtsTokenCount %||% NA_real_
        }
      } else {
        r <- empty; r$id <- x$custom_id; r$ok <- TRUE; r$content <- x$content; r$stop <- "stop"
        r$input_tokens <- 6000; r$cached_tokens <- 0; r$output_tokens <- 150
      }
      r[c("id", "ok", "content", "error", "stop", "input_tokens", "cached_tokens", "output_tokens", "reasoning_tokens")]
    })
    rows <- Filter(Negate(is.null), rows)
    if (!length(rows)) return(tibble(id = character(), ok = logical(), content = character(), error = character(),
                                     stop = character(), input_tokens = numeric(), cached_tokens = numeric(),
                                     output_tokens = numeric(), reasoning_tokens = numeric()))
    bind_rows(lapply(rows, function(r) as_tibble(lapply(r, function(v) if (is.null(v)) NA else v))))
  }

  list(line = line, submit = submit, status = status, download = download, read_results = read_results)
}

# Tests only: a valid answer under codebook v2 without reasoning, made up from the text ("[fail]" in a text: an
# answer that is not JSON; "[notai]": not about AI)
mock_answer <- function(text) {
  if (grepl("[fail]", text, fixed = TRUE)) return("not json")
  if (grepl("[notai]", text, fixed = TRUE))
    return('{"ai_relevant":{"value":false},"topics":null,"targets":null,"emotion":null,"arousal":null,"flags":null}')
  as.character(toJSON(list(
    ai_relevant = list(value = TRUE),
    topics = list(labels = list("ai_art", "labor_automation"), proposed_new_topic = NULL),
    targets = list(list(target = "ai_technology", other_name = NULL, valence = -0.6),
                   list(target = "other", other_name = "teachers", valence = 0.2)),
    emotion = list(label = "anger", targets = list(list(target = "ai_technology", other_name = NULL))),
    arousal = list(value = nchar(text) %% 101L),
    flags = list(seeks_information = grepl("?", text, fixed = TRUE), anti_ai_insult = FALSE)),
    auto_unbox = TRUE, null = "null"))
}
