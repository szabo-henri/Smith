from jarvis_backend.actions.filesystem import (
    list_directory,
    move_file,
    read_file,
    rename_file,
    search_files,
)

# Dispatch table: Ollama gives back a function name as a plain string, this
# is the only thing that turns it into an actual call — never eval/exec.
ACTIONS = {
    "list_directory": list_directory,
    "read_file": read_file,
    "search_files": search_files,
    "move_file": move_file,
    "rename_file": rename_file,
}

# Ollama's function-calling tool schema (OpenAI-compatible `tools` format).
TOOLS = [
    {
        "type": "function",
        "function": {
            "name": "list_directory",
            "description": (
                "List the contents of a directory: file/directory names, sizes, and "
                "modification dates. Restricted to Nemo's whitelisted folders."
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
                "Read the text content of a file. Restricted to Nemo's whitelisted "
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
                "non-glob query, by text content too. Restricted to Nemo's whitelisted "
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
    {
        "type": "function",
        "function": {
            "name": "move_file",
            "description": (
                "Move (or move-and-rename) a file or directory to a new location. "
                "Restricted to Nemo's whitelisted folders on both ends. Requires "
                "explicit user confirmation before running, and refuses to "
                "overwrite anything already at the destination."
            ),
            "parameters": {
                "type": "object",
                "properties": {
                    "source": {
                        "type": "string",
                        "description": (
                            "Path of the file or directory to move, absolute or "
                            "relative to the whitelisted root."
                        ),
                    },
                    "destination": {
                        "type": "string",
                        "description": (
                            "Target path, absolute or relative to the whitelisted root. "
                            "If it's an existing directory, the source is moved into it "
                            "keeping its name; otherwise it's used as the exact new path."
                        ),
                    },
                },
                "required": ["source", "destination"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "rename_file",
            "description": (
                "Rename a file or directory in place, keeping it in the same "
                "directory. Restricted to Nemo's whitelisted folders. Requires "
                "explicit user confirmation before running, and refuses to "
                "overwrite anything already at the new name."
            ),
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {
                        "type": "string",
                        "description": (
                            "Path of the file or directory to rename, absolute or "
                            "relative to the whitelisted root."
                        ),
                    },
                    "new_name": {
                        "type": "string",
                        "description": "New name (filename only, no path separators) for the file or directory.",
                    },
                },
                "required": ["path", "new_name"],
            },
        },
    },
]
