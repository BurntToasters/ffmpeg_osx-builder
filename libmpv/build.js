"use strict";

process.env.DBUILD_PRODUCT = "libmpv";
require("../scripts/dbuild").main().then((status) => {
  process.exitCode = status;
}).catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
