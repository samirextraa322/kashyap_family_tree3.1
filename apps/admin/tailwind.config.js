/** @type {import('tailwindcss').Config} */
// Palette mirrors packages/design-tokens/src/colors.ts
module.exports = {
  content: [
    './src/pages/**/*.{js,ts,jsx,tsx,mdx}',
    './src/components/**/*.{js,ts,jsx,tsx,mdx}',
    './src/app/**/*.{js,ts,jsx,tsx,mdx}',
  ],
  theme: {
    extend: {
      colors: {
        saffron: {
          50: '#fff7ed',
          100: '#ffedd5',
          200: '#fed7aa',
          300: '#fdba74',
          400: '#fb923c',
          500: '#f97316',
          600: '#ea580c',
          700: '#c2410c',
          800: '#9a3412',
          900: '#7c2d12',
          950: '#431407',
        },
        maroon: {
          50: '#fdf2f2',
          100: '#fde8e8',
          200: '#fbd5d5',
          300: '#f8b4b4',
          400: '#f98080',
          500: '#991b1b',
          600: '#7f1d1d',
          700: '#651717',
          800: '#4c1111',
          900: '#330b0b',
        },
        gold: {
          100: '#fef3c7',
          300: '#fcd34d',
          500: '#d97706',
          700: '#b45309',
          900: '#78350f',
        },
        brand: {
          success: '#15803d',
          warning: '#b45309',
          error: '#b91c1c',
          info: '#1d4ed8',
        },
      },
      fontFamily: {
        sans: ['Inter', 'system-ui', '-apple-system', 'Segoe UI', 'Roboto', 'sans-serif'],
      },
    },
  },
  plugins: [],
};
