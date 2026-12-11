# Calling the coding models: shared by 21_model_selection.R (and 22, which runs it) and 23_full_classification.R, so
# Provenance: COMM_5500_Project-Analysis scripts/llm.R (commit cfa247e), brought here on 11 Dec 2026. Unchanged apart from
# paths (one working folder, work_root, in place of source_root), script numbers and file names.
# the full run sends exactly the requests that model selection tested. Needs httr2, jsonlite and openssl.
#
# load_coding_spec(repo, version, reasoning): the prompt, output schema and codebook of a codebook version
#   v1, v2: docs/llm/LLM_Prompt_<v>.md, config/llm_schema_<v>.json, config/codebook_<v>.csv
#   reasoning = FALSE: docs/llm/LLM_Prompt_<v>_no_reasoning.md and config/llm_schema_<v>_no_reasoning.json (made by
#   scripts/dev/make_no_reasoning.py: the same rules and codes, no reasoning fields), with the same codebook
#   prompt_version: the first 10 characters of md5(prompt + schema as sent); responses are saved under it, so a
#   changed prompt or schema starts afresh
# make_llm_client(repo, spec): user_message(), build_body(), build_request(), read_response() for a model row of
#   config/llm_models.csv (providers openai, anthropic, gemini). Keys from docs/API_Keys.txt, read when first needed.

names2 <- function(x) if (is.null(names(x))) rep("", length(x)) else names(x)
strip_bounds <- function(x) {                 # numeric bounds are checked after parsing (not every provider accepts them)
  if (is.list(x)) { x <- x[!names2(x) %in% c("minimum", "maximum")]; lapply(x, strip_bounds) } else x
}

load_coding_spec <- function(repo, version = "v1", reasoning = TRUE) {
  sfx <- if (reasoning) "" else "_no_reasoning"
  files <- c(prompt = file.path("docs", "llm", sprintf("LLM_Prompt_%s%s.md", version, sfx)),
             schema = file.path("config", sprintf("llm_schema_%s%s.json", version, sfx)),
             codebook = file.path("config", sprintf("codebook_%s.csv", version)))
  for (f in files) if (!file.exists(file.path(repo, f)))
    stop("Not found: ", f, if (!reasoning) sprintf(" (make it: python scripts/dev/make_no_reasoning.py %s)", version))
  prompt <- paste(readLines(file.path(repo, files[["prompt"]]), warn = FALSE, encoding = "UTF-8"), collapse = "\n")
  schema_full <- fromJSON(file.path(repo, files[["schema"]]), simplifyVector = FALSE)
  schema_json <- structure(as.character(toJSON(strip_bounds(schema_full$schema), auto_unbox = TRUE, null = "null")),
                           class = "json")
  list(version = version, reasoning = reasoning, prompt_file = files[["prompt"]], schema_file = files[["schema"]],
       codebook_file = files[["codebook"]], prompt = prompt, schema_full = schema_full, schema_json = schema_json,
       prompt_version = substr(as.character(openssl::md5(paste(prompt, schema_json))), 1, 10))
}

make_llm_client <- function(repo, spec) {
  prompt <- spec$prompt; schema_full <- spec$schema_full; schema_json <- spec$schema_json
  keys_file <- file.path(repo, "docs", "API_Keys.txt")
  keys_loaded <- FALSE

  # The text as the prompt's examples show it
  user_message <- function(it) as.character(toJSON(list(subreddit = it$subreddit, kind = it$kind,
                                                        title = if (is.na(it$title)) NULL else it$title,
                                                        text = it$text), auto_unbox = TRUE, null = "null"))

  key_of <- function(provider) {               # read docs/API_Keys.txt once, when a model is first called
    if (!keys_loaded) {
      if (!file.exists(keys_file)) {
        file.copy(file.path(repo, "docs", "API_Keys.example.txt"), keys_file)
        stop("Created ", keys_file, " with placeholders: put your API keys in it (Git ignores it), then run again.")
      }
      readRenviron(keys_file)
      keys_loaded <<- TRUE
    }
    var <- switch(provider, openai = "OPENAI_API_KEY", anthropic = "ANTHROPIC_API_KEY", gemini = "GEMINI_API_KEY")
    k <- Sys.getenv(var)
    if (!nzchar(k) || grepl("^your-.*-here$", k)) stop("No ", var, " yet: replace its placeholder in ", keys_file)
    k
  }

  build_body <- function(m, it) {
    if (m$provider %in% c("openai", "gemini")) {
      url <- if (m$provider == "openai") "https://api.openai.com/v1/chat/completions" else
        "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
      body <- list(model = m$api_model,
                   messages = list(list(role = "system", content = prompt), list(role = "user", content = user_message(it))),
                   response_format = list(type = "json_schema",
                                          json_schema = list(name = schema_full$name, strict = TRUE, schema = schema_json)),
                   max_completion_tokens = as.integer(m$max_tokens))
      if (nzchar(m$reasoning_effort)) body$reasoning_effort <- m$reasoning_effort
    } else if (m$provider == "anthropic") {
      url <- "https://api.anthropic.com/v1/messages"
      body <- list(model = m$api_model, max_tokens = as.integer(m$max_tokens),
                   system = list(list(type = "text", text = prompt, cache_control = list(type = "ephemeral"))),
                   messages = list(list(role = "user", content = user_message(it))),
                   output_config = list(format = list(type = "json_schema", schema = schema_json)))
      if (nzchar(m$reasoning_effort)) body$output_config$effort <- m$reasoning_effort
    } else stop("Unknown provider: ", m$provider)
    if (nzchar(m$temperature)) body$temperature <- as.numeric(m$temperature)
    list(url = url, body = body)
  }

  build_request <- function(m, it) {
    b <- build_body(m, it)
    req <- request(b$url)
    req <- if (m$provider == "anthropic") req_headers(req, `x-api-key` = key_of("anthropic"), `anthropic-version` = "2023-06-01")
           else req_auth_bearer_token(req, key_of(m$provider))
    req |>
      req_body_json(b$body, auto_unbox = TRUE, null = "null", json_verbatim = TRUE) |>
      req_timeout(300) |>
      req_retry(max_tries = 5, retry_on_failure = TRUE, backoff = function(i) min(60, 5 * 2^(i - 1)),
                is_transient = function(resp) resp_status(resp) %in% c(408, 429, 500, 502, 503, 504, 529)) |>
      req_error(is_error = function(resp) FALSE)                  # keep error responses, to save and report them
  }

  # One saved record per response: the JSON text the model returned, tokens, and any error
  read_response <- function(m, resp) {
    if (inherits(resp, "error")) return(list(ok = FALSE, error = conditionMessage(resp)))
    st <- resp_status(resp)
    b <- tryCatch(resp_body_json(resp), error = function(e) NULL)
    if (st >= 400 || is.null(b)) {
      msg <- if (!is.null(b$error$message)) b$error$message else paste("HTTP", st)
      return(list(ok = FALSE, status = st, error = msg))
    }
    if (m$provider == "anthropic") {
      txt <- paste(vapply(Filter(function(x) identical(x$type, "text"), b$content), function(x) x$text, ""), collapse = "")
      u <- b$usage
      inp <- sum(unlist(u[c("input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens")]), na.rm = TRUE)
      list(ok = TRUE, status = st, content = txt, stop = b$stop_reason, input_tokens = inp,
           cached_tokens = if (is.null(u$cache_read_input_tokens)) 0 else u$cache_read_input_tokens,
           output_tokens = u$output_tokens, reasoning_tokens = NA)
    } else {
      ch <- b$choices[[1]]; u <- b$usage
      list(ok = TRUE, status = st, content = if (is.null(ch$message$content)) "" else ch$message$content,
           stop = ch$finish_reason, refusal = ch$message$refusal, input_tokens = u$prompt_tokens,
           cached_tokens = if (is.null(u$prompt_tokens_details$cached_tokens)) 0 else u$prompt_tokens_details$cached_tokens,
           output_tokens = u$completion_tokens,
           reasoning_tokens = if (is.null(u$completion_tokens_details$reasoning_tokens)) NA else u$completion_tokens_details$reasoning_tokens)
    }
  }

  list(user_message = user_message, key_of = key_of, build_body = build_body, build_request = build_request,
       read_response = read_response)
}
