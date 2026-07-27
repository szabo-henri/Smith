from jarvis_backend.actions.filesystem import list_directory, read_file, search_files

# Dispatch table: Ollama gives back a function name as a plain string, this
# is the only thing that turns it into an actual call — never eval/exec.
ACTIONS = {
    "list_directory": list_directory,
    "read_file": read_file,
    "search_files": search_files,
}

# Ollama's function-calling tool schema (OpenAI-compatible `tools` format).
TOOLS = [
    {
        "type": "function",
        "function": {
            "name": "list_directory",
            "description": (
                "List the contents of a directory: file/directory names, sizes, and "
                "modification dates. Restricted to JARVIS's whitelisted folders."
            ),
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {
                        "type": "string",
                        "description": "Directory path, absolute or relative to the whitelisted root.",
                    },
                },
                "required": ["path"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "read_file",
            "description": (
                "Read the text content of a file. Restricted to JARVIS's whitelisted "
                "folders. Refuses files over 1 MB or that aren't valid UTF-8 text."
            ),
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {
                        "type": "string",
                        "description": "File path, absolute or relative to the whitelisted root.",
                    },
                },
                "required": ["path"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "search_files",
            "description": (
                "Search for files by name (glob pattern, e.g. '*.py') or, for a plain "
                "non-glob query, by text content too. Restricted to JARVIS's whitelisted "
                "folders. Returns at most 50 matches."
            ),
            "parameters": {
                "type": "object",
                "properties": {
                    "query": {
                        "type": "string",
                        "description": "Filename glob pattern, or text to search for.",
                    },
                    "path": {
                        "type": "string",
                        "description": "Directory to search under (default: the whitelisted root).",
                    },
                },
                "required": ["query"],
            },
        },
    },
]
