use std::{
    env, fs,
    io::{self, Write},
    path::PathBuf,
    process::{Command, Stdio},
};

use rootcause::Report;

const SERVER: &str = "mac-ani.jkcoxson.com";

fn self_exe() -> PathBuf {
    env::current_exe().unwrap_or_else(|_| PathBuf::from("aurora"))
}

fn read_raw() -> Option<String> {
    let mut line = String::new();
    match io::stdin().read_line(&mut line) {
        Ok(n) if n > 0 => Some(line),
        _ => None,
    }
}

fn ask(prompt: &str) -> Option<String> {
    print!("{prompt}");
    let _ = io::stdout().flush();
    read_raw().map(|s| s.trim().to_string())
}

fn read_hidden(prompt: &str) -> Option<String> {
    print!("{prompt}");
    let _ = io::stdout().flush();
    let stty = std::path::Path::new("/bin/stty");
    if stty.exists() {
        let _ = Command::new(stty).arg("-echo").status();
    }
    let line = read_raw();
    if stty.exists() {
        let _ = Command::new(stty).arg("echo").status();
    }
    println!();
    line.map(|s| s.trim_end_matches(['\r', '\n']).to_string())
}

fn pause(zh: bool) {
    print!(
        "{}",
        if zh {
            "\n按回车返回主菜单…"
        } else {
            "\nPress Enter to return to the menu…"
        }
    );
    let _ = io::stdout().flush();
    let _ = read_raw();
}

fn state_dir() -> PathBuf {
    env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."))
        .join("Library")
        .join("Application Support")
        .join("Aurora")
        .join("isideload-state")
}

fn current_account() -> Option<String> {
    let dir = state_dir();
    let token = dir.join("token");
    if !token.is_file() {
        return None;
    }
    let email = fs::read_to_string(dir.join("apple_id")).ok()?;
    let email = email.trim().to_string();
    Some(if email.is_empty() {
        "<unknown>".to_string()
    } else {
        email
    })
}

fn choose_language() -> bool {
    loop {
        println!("Select language / 选择语言:");
        println!("  1) 中文");
        println!("  2) English");
        match ask("Enter 1 or 2 (default 1): ") {
            Some(s) if s.is_empty() || s == "1" => return true,
            Some(s) if s == "2" => return false,
            Some(_) => continue,
            None => return true,
        }
    }
}

fn normalize_path(raw: &str) -> String {
    let mut s = raw.trim().to_string();
    if (s.starts_with('"') && s.ends_with('"')) || (s.starts_with('\'') && s.ends_with('\'')) {
        if s.len() >= 2 {
            s = s[1..s.len() - 1].to_string();
        }
    }
    let mut unescaped = String::new();
    let mut chars = s.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '\\' {
            if let Some(&next) = chars.peek() {
                if next.is_whitespace() || "()[]&'\"".contains(next) {
                    unescaped.push(next);
                    chars.next();
                    continue;
                }
            }
        }
        unescaped.push(c);
    }
    let home = env::var("HOME").unwrap_or_default();
    if unescaped == "~" {
        home
    } else if let Some(rest) = unescaped.strip_prefix("~/") {
        format!("{home}/{rest}")
    } else {
        unescaped
    }
}

fn print_menu(zh: bool) {
    println!();
    println!("  Aurora {}", env!("CARGO_PKG_VERSION"));
    match current_account() {
        Some(email) => {
            if zh {
                println!("  Apple ID：{email}（已登录，无需重复登录）");
            } else {
                println!("  Apple ID: {email} (signed in — no need to log in again)");
            }
        }
        None => {
            if zh {
                println!("  Apple ID：未登录");
            } else {
                println!("  Apple ID: not signed in");
            }
        }
    }
    println!();
    if zh {
        println!("请选择要做什么（输入数字后回车）：");
        println!("  1) 登录 Apple ID");
        println!("  2) 查看已连接的设备");
        println!("  3) 签名并安装 IPA");
        println!("  4) 仅签名（保存 .ipa）");
        println!("  5) 仅安装已签名 IPA");
        println!("  6) 退出");
    } else {
        println!("What do you want to do? (type a number and press Enter):");
        println!("  1) Log in to Apple ID");
        println!("  2) Show connected devices");
        println!("  3) Sign and install an IPA");
        println!("  4) Sign only (save .ipa)");
        println!("  5) Install an already signed IPA");
        println!("  6) Exit");
    }
}

fn do_login(zh: bool) -> bool {
    println!();
    println!(
        "{}",
        if zh {
            "== 登录 Apple ID =="
        } else {
            "== Log in to Apple ID =="
        }
    );
    if let Some(account) = current_account() {
        println!(
            "{}",
            if zh {
                format!("当前已经登录：{account}")
            } else {
                format!("Already signed in as: {account}")
            }
        );
        println!(
            "{}",
            if zh {
                "一般不需要再登录（重复登录可能会在 Apple ID 的“设备”列表里多出新的 MacBook Pro）。"
            } else {
                "You normally don't need to log in again (repeating it can add another MacBook Pro to your Apple ID device list)."
            }
        );
        let answer = ask(if zh {
            "确定要重新登录吗？输入 y 确认，直接回车取消："
        } else {
            "Really log in again? Type y to confirm, press Enter to cancel: "
        });
        let yes = answer
            .as_deref()
            .map(|s| s.eq_ignore_ascii_case("y") || s.eq_ignore_ascii_case("yes"))
            .unwrap_or(false);
        if !yes {
            println!(
                "{}",
                if zh {
                    "已取消。直接选 3、4 或 5 就能继续。"
                } else {
                    "Cancelled. Choose 3, 4, or 5 to continue."
                }
            );
            return true;
        }
    }
    let Some(email) = ask(if zh {
        "Apple ID（邮箱或手机号）："
    } else {
        "Apple ID (email or phone): "
    }) else {
        return false;
    };
    if email.is_empty() {
        return true;
    }
    let Some(password) = read_hidden(if zh {
        "密码（输入时不显示）："
    } else {
        "Password (hidden): "
    }) else {
        return true;
    };
    if password.is_empty() {
        return true;
    }
    println!(
        "{}",
        if zh {
            "正在登录，请按提示完成双重认证…"
        } else {
            "Signing in — follow the prompts for two-factor authentication…"
        }
    );
    let status = Command::new(self_exe())
        .args(["auth", "login"])
        .env("APPLE_ID", &email)
        .env("APPLE_PASSWORD", &password)
        .status();
    match status {
        Ok(s) if s.success() => {
            println!(
                "\n{}",
                if zh {
                    "登录成功 ✅"
                } else {
                    "Login succeeded ✅"
                }
            );
        }
        Ok(s) => {
            println!(
                "\n{}",
                if zh {
                    "登录失败，请看上面的提示。"
                } else {
                    "Login failed. See the messages above."
                }
            );
            let _ = s;
        }
        Err(err) => {
            println!("Could not start login: {err}");
        }
    }
    pause(zh);
    true
}

fn do_devices(zh: bool) -> bool {
    println!();
    println!(
        "{}",
        if zh {
            "== 已连接的设备 =="
        } else {
            "== Connected devices =="
        }
    );
    match Command::new(self_exe()).args(["device", "list"]).output() {
        Ok(output) => {
            let stdout = String::from_utf8_lossy(&output.stdout);
            let stderr = String::from_utf8_lossy(&output.stderr);
            if !stdout.trim().is_empty() {
                print!("{stdout}");
            } else if output.status.success() {
                println!(
                    "{}",
                    if zh {
                        "没有检测到设备，请用 USB 线连接 iPhone / iPad。"
                    } else {
                        "No device detected. Connect your iPhone / iPad with a USB cable."
                    }
                );
            }
            if !stderr.trim().is_empty() {
                eprintln!("{stderr}");
            }
        }
        Err(err) => println!("Could not check devices: {err}"),
    }
    pause(zh);
    true
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum IpaAction {
    SignInstall,
    SignOnly,
    InstallOnly,
}

fn do_ipa(zh: bool, action: IpaAction) -> bool {
    println!();
    println!(
        "{}",
        match action {
            IpaAction::SignOnly => {
                if zh { "== 仅签名 ==" } else { "== Sign only ==" }
            }
            IpaAction::InstallOnly => {
                if zh { "== 仅安装已签名 IPA ==" } else { "== Install an already signed IPA ==" }
            }
            IpaAction::SignInstall => {
                if zh { "== 签名并安装 ==" } else { "== Sign and install ==" }
            }
        }
    );
    if action != IpaAction::InstallOnly && current_account().is_none() {
        println!(
            "{}",
            if zh {
                "还没有登录 Apple ID，请先选 1 登录。"
            } else {
                "You're not signed in. Choose 1 to log in first."
            }
        );
        pause(zh);
        return true;
    }
    if action == IpaAction::InstallOnly {
        println!(
            "{}",
            if zh {
                "仅安装不会重新签名，也不需要登录 Apple ID；IPA 本身必须已经签名。"
            } else {
                "Install only does not sign or require an Apple ID. The IPA must already be signed."
            }
        );
    }
    let Some(raw) = ask(if zh {
        "把 .ipa 文件拖到这里，然后按回车："
    } else {
        "Drag the .ipa file here, then press Enter: "
    }) else {
        return false;
    };
    if raw.is_empty() {
        return true;
    }
    let path = normalize_path(&raw);
    if !path.to_lowercase().ends_with(".ipa") {
        println!(
            "{}",
            if zh {
                "这不是 .ipa 文件。"
            } else {
                "That is not an .ipa file."
            }
        );
        pause(zh);
        return true;
    }
    if !std::path::Path::new(&path).is_file() {
        println!(
            "{}",
            if zh {
                "找不到这个文件："
            } else {
                "File not found: "
            }
        );
        println!("{path}");
        pause(zh);
        return true;
    }
    let mut cmd = Command::new(self_exe());
    let path_arg = path.as_str();
    match action {
        IpaAction::SignOnly => {
            cmd.args(["sign", "-s", SERVER, path_arg, "-x", "reuse-main"]);
        }
        IpaAction::InstallOnly => {
            cmd.args(["install", path_arg]);
        }
        IpaAction::SignInstall => {
            cmd.args(["sideload", "-s", SERVER, path_arg, "-x", "reuse-main"]);
        }
    }
    cmd.stdin(Stdio::inherit())
        .stdout(Stdio::inherit())
        .stderr(Stdio::inherit());
    match cmd.status() {
        Ok(s) if s.success() => {
            println!(
                "\n{}",
                match action {
                    IpaAction::SignOnly => if zh {
                        "完成 ✅ 签名文件已保存到文稿文件夹（~/Documents）"
                    } else {
                        "Done ✅ The signed .ipa was saved to ~/Documents"
                    },
                    IpaAction::InstallOnly | IpaAction::SignInstall => if zh {
                        "安装完成 ✅"
                    } else {
                        "Installed ✅"
                    },
                }
            );
        }
        Ok(s) => {
            println!(
                "\n{}",
                if zh {
                    "失败了，请看上面的错误信息。"
                } else {
                    "Failed. See the messages above."
                }
            );
            let _ = s;
        }
        Err(err) => println!("Could not run the command: {err}"),
    }
    pause(zh);
    true
}

pub async fn run_interactive() -> Result<(), Report> {
    let zh = choose_language();
    loop {
        print_menu(zh);
        let Some(choice) = ask(if zh {
            "请输入序号: "
        } else {
            "Enter a number: "
        }) else {
            println!();
            break;
        };
        match choice.trim() {
            "1" => {
                if !do_login(zh) {
                    break;
                }
            }
            "2" => {
                if !do_devices(zh) {
                    break;
                }
            }
            "3" => {
                if !do_ipa(zh, IpaAction::SignInstall) {
                    break;
                }
            }
            "4" => {
                if !do_ipa(zh, IpaAction::SignOnly) {
                    break;
                }
            }
            "5" => {
                if !do_ipa(zh, IpaAction::InstallOnly) {
                    break;
                }
            }
            "6" | "q" | "Q" | "exit" | "quit" => {
                println!(
                    "{}",
                    if zh {
                        "再见 👋"
                    } else {
                        "Goodbye 👋"
                    }
                );
                break;
            }
            "" => continue,
            _ => println!(
                "{}",
                if zh {
                    "请输入 1–6 之间的数字。"
                } else {
                    "Please enter a number from 1 to 6."
                }
            ),
        }
    }
    Ok(())
}
