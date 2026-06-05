{ lib }:

let
  inherit (builtins)
    all
    attrValues
    filter
    foldl'
    head
    length
    mapAttrs
    readDir
    ;
  inherit (lib)
    concatMapAttrs
    fix
    flatten
    flip
    getAttrFromPath
    isFunction
    nameValuePair
    optionalAttrs
    pipe
    remove
    take
    ;

  entry = { isDir, path, ... }:
    "${if isDir then "directory" else "file"} '${path}'";

  # 1. View maps internal tree nodes to the final exposed layout
  view = { cursor ? [ ], node, pov, transformer }:
    if node.isDir then
      transformer cursor
        (flip concatMapAttrs node.children
          (name: node: optionalAttrs
            {
              public = true;
              root = pov != "external";
              super = pov != "external" && take (length cursor) pov == cursor;
            }.${node.visibility}
            {
              ${name} = view {
                cursor = cursor ++ [ name ];
                inherit node pov transformer;
              };
            }))
    else
      node.content;

  # 2. Aggregator rewritten to safely split pure paths vs flake strings
  aggregate = { src, matchers, inputs, tree, flakeSelf }:
    let
      aggregateEntry = path: type:
        let
          # Mocking haumea's standard path parser for local workspace
          # Assumes standard files are public. Files starting with '_' can be hidden.
          parsed = 
            if lib.hasPrefix "." path then null
            else if lib.hasPrefix "_" path then 
              { name = lib.removePrefix "_" (lib.removeSuffix ".nix" path); visibility = "private"; stripped = path; }
            else 
              { name = lib.removeSuffix ".nix" path; visibility = "public"; stripped = path; };
          
          inherit (parsed) name visibility stripped;
          matches = filter (m: m.matches stripped) matchers;
        in
        if parsed == null then
          null
        else if type == "directory" then
          nameValuePair name
            {
              inherit path visibility;
              isDir = true;
              children = aggregate {
                inherit inputs matchers flakeSelf;
                src = src + "/${path}";
                tree = tree // {
                  pov = tree.pov ++ [ name ];
                };
              };
            }
        else if type == "regular" && matches != [ ] then
          nameValuePair name
            {
              inherit path visibility;
              isDir = false;
              content = fix (self:
                (head matches).loader
                  (inputs // {
                    # Injecting the Flake's actual `self` alongside the file's scoped `self`
                    flakeSelf = flakeSelf; 
                    self = self;
                    super = getAttrFromPath tree.pov (view tree);
                    root = view tree;
                  })
                  (src + "/${path}"));
            }
        else
          null;
    in
    pipe src [
      readDir
      (mapAttrs aggregateEntry)
      attrValues
      (remove null)
      (flip foldl' { }
        (acc: { name, value }:
          if acc ? ${name} then
            throw ''
              Flake traversal failed at ${toString src}
              - ${entry acc.${name}} conflicts with ${entry value}
            ''
          else
            acc // {
              ${name} = value;
            }))
    ];
in

# 3. Main entry point tailored for Flakes
{ self                  # Pass your flake's `self` parameter here
, src ? self.outPath    # Defaults to the root of the flake
, loader ? (inputs: path: import path) # Default standard nix loader
, inputs ? { }
, transformer ? [ ]
}:

let
  transformer' = cursor: flip pipe
    (map (t: t cursor) (flatten transformer));
    
  # Simple default matcher for Nix files if custom matchers aren't provided
  defaultMatchers = [
    {
      matches = path: lib.hasSuffix ".nix" path;
      loader = loader;
    }
  ];
in

assert all
  (name: inputs ? ${name}
    -> throw "'${name}' cannot be used as the name of an input")
  [ "self" "super" "root" "flakeSelf" ];

view {
  pov = "external";
  transformer = transformer';
  node = fix (node: {
    isDir = true;
    children = aggregate {
      inherit src inputs;
      flakeSelf = self; # Pass self down the tree
      matchers = if isFunction loader then defaultMatchers else loader;
      tree = {
        pov = [ ];
        transformer = transformer';
        inherit node;
      };
    };
  });
}
