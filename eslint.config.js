// ESLint flat config for the Node tooling under tools/ (ESM, Node 20+).
import js from "@eslint/js";
import globals from "globals";

export default [
  {
    ignores: [
      "**/node_modules/**",
      "**/.cache/**",
      "build/**",
      "dist/**",
      // Browser bundles / generated output of other tools
      "tools/**/dist/**",
      "tools/**/build/**",
      "tools/**/public/vendor/**",
    ],
  },
  js.configs.recommended,
  {
    files: ["**/*.js", "**/*.mjs"],
    languageOptions: {
      ecmaVersion: 2023,
      sourceType: "module",
      globals: { ...globals.node },
    },
    rules: {
      "no-unused-vars": ["error", { argsIgnorePattern: "^_", caughtErrors: "none" }],
      "prefer-const": "error",
      eqeqeq: ["error", "always", { null: "ignore" }],
      "no-var": "error",
    },
  },
  {
    // Files that run in the browser (e.g. UI preview pages), if any are added later.
    files: ["tools/**/browser/**/*.js", "tools/**/public/**/*.js", "tools/**/web/**/*.js"],
    languageOptions: { globals: { ...globals.browser } },
  },
];
